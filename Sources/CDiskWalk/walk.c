#include "walk.h"
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/resource.h>
#include <sys/vnode.h>
#include <unistd.h>

enum {
    THREADS = 8,  // 16 was barely faster and used 60 percent more CPU time.
    BUFFER_SIZE = 128 * 1024,
    BLOCK_SIZE = 256 * 1024,
};

walk_control *walk_control_create(void) { return calloc(1, sizeof(walk_control)); }
void walk_control_free(walk_control *control) { free(control); }
void walk_control_cancel(walk_control *control) { atomic_store(&control->cancelled, true); }
bool walk_control_is_cancelled(const walk_control *control) { return atomic_load(&control->cancelled); }
uint64_t walk_control_files(const walk_control *control) { return atomic_load(&control->files); }
uint64_t walk_control_bytes(const walk_control *control) { return atomic_load(&control->bytes); }

bool contains(const char *const *names, const char *name) {
    for (; names && *names; names++) if (strcmp(*names, name) == 0) return true;
    return false;
}

// Attributes are packed without alignment, in the fixed order of getattrlist(2).
#define TAKE(cursor, variable) (memcpy(&(variable), (cursor), sizeof(variable)), (cursor) += sizeof(variable))

bool read_entries(int folder, bool private_only, char *buffer, void (*handle)(void *, const entry *), void *context) {
    struct attrlist request = {
        .bitmapcount = ATTR_BIT_MAP_COUNT,
        .commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_ERROR | ATTR_CMN_OBJTYPE
            | ATTR_CMN_MODTIME | ATTR_CMN_FILEID,
        .dirattr = ATTR_DIR_MOUNTSTATUS,
        .fileattr = ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE,
        .forkattr = private_only ? ATTR_CMNEXT_PRIVATESIZE : 0,
    };
    bool complete = true;
    int count;
    // One system call returns many files, which costs far less than asking for each file.
    while ((count = getattrlistbulk(folder, &request, buffer, BUFFER_SIZE, private_only ? FSOPT_ATTR_CMN_EXTENDED : 0)) > 0) {
        char *start = buffer;
        for (int i = 0; i < count; i++) {
            char *cursor = start;
            uint32_t length = 0, kind = 0, mount = 0, error = 0;
            struct timespec changed = {0};
            attribute_set_t returned;
            entry e = {.links = 1};

            TAKE(cursor, length);
            TAKE(cursor, returned);
            if (returned.commonattr & ATTR_CMN_ERROR) TAKE(cursor, error);
            if (returned.commonattr & ATTR_CMN_NAME) {
                attrreference_t reference;
                memcpy(&reference, cursor, sizeof(reference));
                e.name = cursor + reference.attr_dataoffset;
                cursor += sizeof(reference);
            }
            if (returned.commonattr & ATTR_CMN_OBJTYPE) TAKE(cursor, kind);
            if (returned.commonattr & ATTR_CMN_MODTIME) TAKE(cursor, changed);
            if (returned.commonattr & ATTR_CMN_FILEID) TAKE(cursor, e.inode);
            if (returned.dirattr & ATTR_DIR_MOUNTSTATUS) TAKE(cursor, mount);
            if (returned.fileattr & ATTR_FILE_LINKCOUNT) TAKE(cursor, e.links);
            if (returned.fileattr & ATTR_FILE_ALLOCSIZE) TAKE(cursor, e.size);
            if (returned.forkattr & ATTR_CMNEXT_PRIVATESIZE) TAKE(cursor, e.size);
            start += length;

            if (error || !e.name) { complete = false; continue; }
            if (mount & DIR_MNTSTATUS_MNTPOINT) continue;
            e.is_folder = kind == VDIR;
            e.changed = changed.tv_sec;
            handle(context, &e);
        }
    }
    return complete && count == 0;
}

// MARK: Arena

void *arena_take(arena *a, size_t size) {
    size = (size + 7) & ~(size_t)7;
    if (size > a->left) {
        size_t block = size + sizeof(arena_block) > BLOCK_SIZE ? size + sizeof(arena_block) : BLOCK_SIZE;
        arena_block *fresh = malloc(block);
        if (!fresh) abort();
        fresh->next = a->blocks;
        a->blocks = fresh;
        a->position = (char *)(fresh + 1);
        a->left = block - sizeof(arena_block);
    }
    void *result = a->position;
    a->position += size;
    a->left -= size;
    return result;
}

char *arena_string(arena *a, const char *text, size_t length) {
    char *copy = arena_take(a, length + 1);
    memcpy(copy, text, length);
    copy[length] = 0;
    return copy;
}

void arena_free(arena *a) {
    for (arena_block *block = a->blocks; block;) {
        arena_block *next = block->next;
        free(block);
        block = next;
    }
    *a = (arena){0};
}

// MARK: Queue

void queue_start(work_queue *queue) {
    pthread_mutex_init(&queue->lock, NULL);
    pthread_cond_init(&queue->changed, NULL);
}

void queue_add(work_queue *queue, void *const *items, size_t count) {
    if (count == 0) return;
    pthread_mutex_lock(&queue->lock);
    if (queue->count + count > queue->capacity) {
        size_t larger = (queue->count + count) * 2;
        void **grown = realloc(queue->items, larger * sizeof(*grown));
        if (!grown) abort();
        queue->items = grown;
        queue->capacity = larger;
    }
    memcpy(queue->items + queue->count, items, count * sizeof(*items));
    queue->count += count;
    pthread_cond_broadcast(&queue->changed);
    pthread_mutex_unlock(&queue->lock);
}

static void *work(void *context) {
    work_queue *queue = context;
    // Listing a cloud-only folder must not make macOS download it.
    setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF);
    char *buffer = malloc(BUFFER_SIZE);
    if (!buffer) abort();
    arena memory = {0};
    pthread_mutex_lock(&queue->lock);
    for (;;) {
        while (queue->count == 0 && queue->working) pthread_cond_wait(&queue->changed, &queue->lock);
        if (queue->count == 0) break;
        // The newest item goes first, which keeps the list short.
        void *item = queue->items[--queue->count];
        queue->working++;
        pthread_mutex_unlock(&queue->lock);
        queue->handle(queue, item, buffer, &memory);
        pthread_mutex_lock(&queue->lock);
        queue->working--;
        if (queue->count == 0 && queue->working == 0) pthread_cond_broadcast(&queue->changed);
    }
    if (memory.blocks) {
        arena_block *last = memory.blocks;
        while (last->next) last = last->next;
        last->next = queue->memory.blocks;
        queue->memory.blocks = memory.blocks;
    }
    pthread_mutex_unlock(&queue->lock);
    free(buffer);
    return NULL;
}

void queue_run(work_queue *queue) {
    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    // macOS slows down disk reads of low priority threads, which made a scan take minutes.
    pthread_attr_set_qos_class_np(&attributes, QOS_CLASS_USER_INITIATED, 0);
    pthread_t threads[THREADS];
    int started = 0;
    while (started < THREADS && pthread_create(&threads[started], &attributes, work, queue) == 0) started++;
    if (started == 0) work(queue);
    for (int i = 0; i < started; i++) pthread_join(threads[i], NULL);
    pthread_attr_destroy(&attributes);
    pthread_cond_destroy(&queue->changed);
    pthread_mutex_destroy(&queue->lock);
    free(queue->items);
    queue->items = NULL;
}

// MARK: Table

static table_entry *table_slot(table_entry *entries, size_t capacity, uint64_t key) {
    size_t index = (key * 0x9E3779B97F4A7C15ull) >> 24;
    for (;; index++) {
        table_entry *found = &entries[index & (capacity - 1)];
        if (found->key == key || found->key == 0) return found;
    }
}

table_entry *table_find(table *t, uint64_t key) {
    if ((t->count + 1) * 4 > t->capacity * 3) {
        size_t larger = t->capacity ? t->capacity * 2 : 1024;
        table_entry *entries = calloc(larger, sizeof(*entries));
        if (!entries) return NULL;
        for (size_t i = 0; i < t->capacity; i++) {
            if (t->entries[i].key) *table_slot(entries, larger, t->entries[i].key) = t->entries[i];
        }
        free(t->entries);
        t->entries = entries;
        t->capacity = larger;
    }
    table_entry *found = table_slot(t->entries, t->capacity, key);
    if (found->key == 0) {
        found->key = key;
        t->count++;
    }
    return found;
}
