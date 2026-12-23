#include "walk.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/mman.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <unistd.h>

// Files from this size on are told apart by their clone id. It costs a system call per file.
enum { CLONE_MINIMUM = 64 * 1024, MAX_DEPTH = 1000 };
static const uint64_t HARD_LINK = 1ull << 63;

enum { UNREADABLE = 1, SKIPPED = 2, SAVED_FLAGS = 3, QUEUED = 4, DEEP = 8 };

typedef struct {
    /// Equal for files that share blocks. Zero when nothing else can share them.
    uint64_t key;
    uint64_t size;
    /// Empty when the file is too small to list. Then the inode is not kept in the saved index either.
    const char *name;
    uint64_t inode;
} index_file;

typedef struct index_folder {
    struct index_folder *parent, *next, *children;
    const char *name;
    uint64_t inode;
    /// Files that are small and share nothing.
    uint64_t plain;
    index_file *files;
    uint32_t file_count;
    uint8_t flags;
} index_folder;

struct disk_index {
    /// Linked by `next`. Their names are whole paths. A root that does not exist is left out.
    index_folder *roots;
    char **root_paths, **skip_paths;
    uint64_t minimum;
    int32_t device;
    index_stamp stamp;
    arena memory;
    /// Names of a loaded index stay in its file. Those pages do not count as used memory.
    void *map;
    size_t map_size;
};

static char **copy_list(const char *const *list) {
    size_t count = 0;
    while (list && list[count]) count++;
    char **copy = calloc(count + 1, sizeof(*copy));
    if (!copy) abort();
    for (size_t i = 0; i < count; i++) if (!(copy[i] = strdup(list[i]))) abort();
    return copy;
}

static void free_list(char **list) {
    for (size_t i = 0; list && list[i]; i++) free(list[i]);
    free(list);
}

static disk_index *new_index(const char *const *roots, const char *const *skip_paths, uint64_t minimum) {
    disk_index *index = calloc(1, sizeof(*index));
    if (!index) abort();
    index->root_paths = copy_list(roots);
    index->skip_paths = copy_list(skip_paths);
    index->minimum = minimum;
    return index;
}

void disk_index_free(disk_index *index) {
    if (!index) return;
    free_list(index->root_paths);
    free_list(index->skip_paths);
    arena_free(&index->memory);
    if (index->map) munmap(index->map, index->map_size);
    free(index);
}

index_stamp disk_index_stamp(const disk_index *index) { return index->stamp; }
void disk_index_set_stamp(disk_index *index, index_stamp stamp) { index->stamp = stamp; }

// MARK: Reading folders

typedef struct { disk_index *index; walk_control *control; } reading;
typedef struct found { index_folder *folder; struct found *next; } found;

typedef struct {
    reading *r;
    index_folder *folder;
    arena *memory;
    int directory;
    /// Subfolders from before, to keep those that are still there. Searched from where the last one was found.
    index_folder *old, *cursor;
    /// What is in the folder now. The old list is still being searched, so its own links stay until the end.
    found *first, **last;
    void **fresh;
    size_t fresh_count, fresh_capacity;
    index_file *files;
    size_t file_count, file_capacity;
    uint64_t plain, seen_files, seen_bytes;
} listing;

static bool build_path(const index_folder *folder, char *buffer, const char **path) {
    char *start = buffer + MAXPATHLEN - 1;
    *start = 0;
    for (; folder; folder = folder->parent) {
        size_t length = strlen(folder->name);
        if ((size_t)(start - buffer) < length + 1) return false;
        start -= length;
        memcpy(start, folder->name, length);
        if (folder->parent) *--start = '/';
    }
    *path = start;
    return true;
}

static uint64_t clone_id(int directory, const char *name) {
    struct attrlist request = {.bitmapcount = ATTR_BIT_MAP_COUNT, .forkattr = ATTR_CMNEXT_CLONEID};
    struct __attribute__((packed)) { uint32_t length; uint64_t id; } reply = {0};
    if (getattrlistat(directory, name, &request, &reply, sizeof(reply), FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED) != 0
        || reply.length < sizeof(reply)) return 0;
    return reply.id & ~HARD_LINK;
}

static index_folder *keep_old(listing *l, const entry *e) {
    index_folder *start = l->cursor ? l->cursor : l->old, *candidate = start;
    while (candidate) {
        if (candidate->inode == e->inode && strcmp(candidate->name, e->name) == 0) {
            l->cursor = candidate->next;
            return candidate;
        }
        candidate = candidate->next ? candidate->next : l->old;
        if (candidate == start) break;
    }
    return NULL;
}

static void take(void *context, const entry *e) {
    listing *l = context;
    if (e->is_folder) {
        index_folder *child = keep_old(l, e);
        if (!child) {
            child = arena_take(l->memory, sizeof(*child));
            *child = (index_folder){
                .parent = l->folder, .name = arena_string(l->memory, e->name, strlen(e->name)), .inode = e->inode, .flags = DEEP,
            };
            if (l->fresh_count == l->fresh_capacity) {
                l->fresh_capacity = l->fresh_capacity ? l->fresh_capacity * 2 : 16;
                if (!(l->fresh = realloc(l->fresh, l->fresh_capacity * sizeof(*l->fresh)))) abort();
            }
            l->fresh[l->fresh_count++] = child;
        }
        found *f = arena_take(l->memory, sizeof(*f));
        *f = (found){child, NULL};
        *l->last = f;
        l->last = &f->next;
        return;
    }
    l->seen_files++;
    l->seen_bytes += e->size;
    if (e->size == 0) return;
    index_file file = {.size = e->size, .name = "", .inode = e->inode};
    // Hard links to one file have the same clone id, so large files need only that.
    if (e->size >= CLONE_MINIMUM) file.key = clone_id(l->directory, e->name);
    if (file.key == 0 && e->links > 1) file.key = e->inode | HARD_LINK;
    if (e->size >= l->r->index->minimum) file.name = arena_string(l->memory, e->name, strlen(e->name));
    else if (file.key == 0) { l->plain += e->size; return; }
    if (l->file_count == l->file_capacity) {
        l->file_capacity = l->file_capacity ? l->file_capacity * 2 : 16;
        if (!(l->files = realloc(l->files, l->file_capacity * sizeof(*l->files)))) abort();
    }
    l->files[l->file_count++] = file;
}

/// Reads one folder again. Subfolders that were there before keep what is known about them.
static void read_folder(work_queue *queue, void *item, char *buffer, arena *memory) {
    reading *r = queue->context;
    index_folder *folder = item;
    if (walk_control_is_cancelled(r->control)) return;
    listing l = {.r = r, .folder = folder, .memory = memory, .old = folder->flags & DEEP ? NULL : folder->children};
    l.last = &l.first;
    uint8_t flags = 0;

    char space[MAXPATHLEN];
    const char *path;
    if (!build_path(folder, space, &path)) flags = UNREADABLE;
    else if (contains((const char *const *)r->index->skip_paths, path)) flags = SKIPPED;
    else if ((l.directory = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)) < 0) {
        flags = errno == ENOENT ? 0 : UNREADABLE;
    } else {
        if (!read_entries(l.directory, false, buffer, take, &l)) flags = UNREADABLE;
        close(l.directory);
    }

    folder->children = NULL;
    index_folder **last = &folder->children;
    for (found *f = l.first; f; f = f->next) {
        *last = f->folder;
        last = &f->folder->next;
    }
    *last = NULL;
    folder->plain = l.plain;
    folder->files = NULL;
    folder->file_count = (uint32_t)l.file_count;
    if (l.file_count) {
        folder->files = arena_take(memory, l.file_count * sizeof(*l.files));
        memcpy(folder->files, l.files, l.file_count * sizeof(*l.files));
    }
    folder->flags = flags;
    atomic_fetch_add(&r->control->files, l.seen_files);
    atomic_fetch_add(&r->control->bytes, l.seen_bytes);
    queue_add(queue, l.fresh, l.fresh_count);
    free(l.fresh);
    free(l.files);
}

static void run(disk_index *index, walk_control *control, void **folders, size_t count) {
    reading r = {index, control};
    work_queue queue = {.handle = read_folder, .context = &r};
    queue_start(&queue);
    queue_add(&queue, folders, count);
    queue_run(&queue);
    // Put the blocks behind ours, because ours may still have room.
    arena_block **last = &index->memory.blocks;
    while (*last) last = &(*last)->next;
    *last = queue.memory.blocks;
}

disk_index *disk_index_scan(
    const char *const *roots, const char *const *skip_paths, uint64_t minimum, walk_control *control) {
    disk_index *index = new_index(roots, skip_paths, minimum);
    void *folders[64];
    size_t count = 0;
    index_folder **last = &index->roots;
    for (; *roots && count < 64; roots++) {
        struct stat info;
        if (lstat(*roots, &info) != 0 || !S_ISDIR(info.st_mode)) continue;
        if (count == 0) index->device = info.st_dev;
        index_folder *root = arena_take(&index->memory, sizeof(*root));
        *root = (index_folder){.name = arena_string(&index->memory, *roots, strlen(*roots)), .inode = info.st_ino, .flags = DEEP};
        *last = root;
        last = &root->next;
        folders[count++] = root;
    }
    run(index, control, folders, count);
    return index;
}

/// The folder at this path, or the closest one above it that the index knows. NULL outside the roots.
static index_folder *closest(disk_index *index, const char *path, bool *exact) {
    *exact = false;
    for (index_folder *root = index->roots; root; root = root->next) {
        size_t length = strlen(root->name);
        if (strncmp(path, root->name, length) != 0 || (path[length] != '/' && path[length] != 0)) continue;
        index_folder *folder = root;
        const char *part = path + length;
        char prefix[MAXPATHLEN];
        while (*part == '/') {
            const char *name = part + 1, *end = strchr(name, '/');
            size_t size = end ? (size_t)(end - name) : strlen(name);
            index_folder *child = folder->children;
            while (child && (strncmp(child->name, name, size) != 0 || child->name[size] != 0)) child = child->next;
            if (!child) {
                // The log can spell accented letters in another way than the folder does.
                struct stat info;
                size_t whole = (size_t)(name - path) + size;
                if (whole >= sizeof(prefix)) return folder;
                memcpy(prefix, path, whole);
                prefix[whole] = 0;
                if (lstat(prefix, &info) != 0) return folder;
                for (child = folder->children; child && child->inode != info.st_ino;) child = child->next;
                if (!child) return folder;
            }
            folder = child;
            part = name + size;
        }
        *exact = true;
        return folder;
    }
    return NULL;
}

void disk_index_refresh(
    disk_index *index, const char *const *folders, const bool *deep, size_t count, walk_control *control) {
    void **queued = calloc(count + 1, sizeof(*queued));
    if (!queued) abort();
    size_t total = 0;
    for (size_t i = 0; i < count; i++) {
        bool exact;
        index_folder *folder = closest(index, folders[i], &exact);
        // An unknown folder is new, so the folder above it finds it.
        if (!folder || folder->flags & SKIPPED) continue;
        if (exact && deep[i]) folder->flags |= DEEP;
        if (folder->flags & QUEUED) continue;
        folder->flags |= QUEUED;
        queued[total++] = folder;
    }
    run(index, control, queued, total);
    free(queued);
}

// MARK: Totals

typedef struct {
    disk_index *index;
    table owners;
    uint64_t unreadable;
    bool *skipped;
} totals;

static uint64_t rank(uint64_t root, const index_folder *folder) { return (root << 56) | (folder->inode & 0xffffffffffffffull); }

/// First pass: for every shared file, find the folder it counts for.
static void find_owners(totals *t, const index_folder *folder, uint64_t root) {
    uint64_t mine = rank(root, folder);
    for (uint32_t i = 0; i < folder->file_count; i++) {
        if (!folder->files[i].key) continue;
        table_entry *owner = table_find(&t->owners, folder->files[i].key);
        if (owner && (owner->value == 0 || mine < owner->value)) owner->value = mine;
    }
    for (const index_folder *child = folder->children; child; child = child->next) find_owners(t, child, root);
}

static scan_node *new_node(const char *name, uint64_t size, uint64_t inode, int32_t device) {
    scan_node *node = calloc(1, sizeof(*node));
    if (!node || !(node->name = strdup(name))) abort();
    node->size = size;
    node->inode = inode;
    node->device = device;
    return node;
}

/// Second pass: add up. Returns a node when the folder is large enough to list, or is a root.
static scan_node *add_up(totals *t, const index_folder *folder, uint64_t root, uint64_t *size) {
    scan_node *listed = NULL;
    uint64_t total = folder->plain, smaller = folder->plain, mine = rank(root, folder);
    for (uint32_t i = 0; i < folder->file_count; i++) {
        const index_file *file = &folder->files[i];
        if (file->key) {
            table_entry *owner = table_find(&t->owners, file->key);
            if (!owner || owner->value != mine) continue;
            owner->value = UINT64_MAX;  // Counted. Another link in this folder must not count again.
        }
        total += file->size;
        if (file->size < t->index->minimum) { smaller += file->size; continue; }
        scan_node *node = new_node(file->name, file->size, file->inode, t->index->device);
        node->next = listed;
        listed = node;
    }
    if (folder->flags & UNREADABLE) t->unreadable++;
    if (folder->flags & SKIPPED && t->skipped) {
        char space[MAXPATHLEN];
        const char *path;
        for (size_t i = 0; build_path(folder, space, &path) && t->index->skip_paths[i]; i++) {
            if (strcmp(t->index->skip_paths[i], path) == 0) t->skipped[i] = true;
        }
    }
    for (const index_folder *child = folder->children; child; child = child->next) {
        uint64_t child_size = 0;
        scan_node *node = add_up(t, child, root, &child_size);
        total += child_size;
        if (node) { node->next = listed; listed = node; } else smaller += child_size;
    }
    *size = total;
    // When the folder is too small to list, nothing inside it can be large enough either.
    if (folder->parent && total < t->index->minimum) return NULL;
    scan_node *node = new_node(folder->name, total, folder->inode, t->index->device);
    node->is_folder = true;
    node->smaller = smaller;
    node->children = listed;
    return node;
}

scan_node *disk_index_summary(disk_index *index, uint64_t *unreadable, bool *skipped) {
    totals t = {.index = index, .skipped = skipped};
    uint64_t number = 1;
    for (const index_folder *root = index->roots; root; root = root->next) find_owners(&t, root, number++);
    scan_node *first = NULL, **last = &first;
    number = 1;
    for (const index_folder *root = index->roots; root; root = root->next) {
        uint64_t size;
        *last = add_up(&t, root, number++, &size);
        last = &(*last)->next;
    }
    free(t.owners.entries);
    *unreadable = t.unreadable;
    return first;
}

void scan_node_free(scan_node *node) {
    while (node) {
        scan_node *next = node->next;
        scan_node_free(node->children);
        free(node->name);
        free(node);
        node = next;
    }
}

// MARK: File

static const char MAGIC[8] = "HEADIDX1", END[8] = "COMPLETE";

static void put_number(FILE *file, uint64_t value) {
    for (; value >= 0x80; value >>= 7) putc_unlocked((int)(value & 0x7f) | 0x80, file);
    putc_unlocked((int)value, file);
}

static void put_text(FILE *file, const char *text) { fwrite(text, strlen(text) + 1, 1, file); }

static void put_folder(FILE *file, const index_folder *folder) {
    uint64_t children = 0;
    for (const index_folder *child = folder->children; child; child = child->next) children++;
    putc_unlocked(folder->flags & SAVED_FLAGS, file);
    put_text(file, folder->name);
    put_number(file, folder->inode);
    put_number(file, folder->plain);
    put_number(file, folder->file_count);
    put_number(file, children);
    for (uint32_t i = 0; i < folder->file_count; i++) {
        put_number(file, folder->files[i].key);
        put_number(file, folder->files[i].size);
        put_text(file, folder->files[i].name);
        if (*folder->files[i].name) put_number(file, folder->files[i].inode);
    }
    for (const index_folder *child = folder->children; child; child = child->next) put_folder(file, child);
}

static void put_list(FILE *file, char *const *list) {
    for (; *list; list++) put_text(file, *list);
    put_text(file, "");
}

bool disk_index_save(const disk_index *index, const char *path) {
    char temporary[MAXPATHLEN];
    if (snprintf(temporary, sizeof(temporary), "%s.new", path) >= (int)sizeof(temporary)) return false;
    // The index lists file names, so only this user may read it.
    int descriptor = open(temporary, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    FILE *file = descriptor < 0 ? NULL : fdopen(descriptor, "w");
    if (!file) return false;
    setvbuf(file, NULL, _IOFBF, 256 * 1024);
    fwrite(MAGIC, sizeof(MAGIC), 1, file);
    fwrite(&index->stamp, sizeof(index->stamp), 1, file);
    fwrite(&index->minimum, sizeof(index->minimum), 1, file);
    fwrite(&index->device, sizeof(index->device), 1, file);
    put_list(file, index->root_paths);
    put_list(file, index->skip_paths);
    uint64_t roots = 0;
    for (const index_folder *root = index->roots; root; root = root->next) roots++;
    put_number(file, roots);
    for (const index_folder *root = index->roots; root; root = root->next) put_folder(file, root);
    fwrite(END, sizeof(END), 1, file);
    bool ok = !ferror(file);
    ok = fclose(file) == 0 && ok;
    ok = ok && rename(temporary, path) == 0;
    if (!ok) unlink(temporary);
    return ok;
}

typedef struct { const char *position, *end; bool damaged; arena *memory; } reader;

static uint64_t get_number(reader *r) {
    uint64_t value = 0;
    for (int shift = 0; shift < 64; shift += 7) {
        if (r->position >= r->end) break;
        uint8_t byte = (uint8_t)*r->position++;
        value |= (uint64_t)(byte & 0x7f) << shift;
        if (byte < 0x80) return value;
    }
    r->damaged = true;
    return 0;
}

static const char *get_text(reader *r) {
    const char *text = r->position;
    const char *end = text < r->end ? memchr(text, 0, (size_t)(r->end - text)) : NULL;
    if (!end) { r->damaged = true; return ""; }
    r->position = end + 1;
    return text;
}

static void get_bytes(reader *r, void *target, size_t size) {
    if ((size_t)(r->end - r->position) < size) { r->damaged = true; return; }
    memcpy(target, r->position, size);
    r->position += size;
}

static index_folder *get_folder(reader *r, index_folder *parent, int depth) {
    if (depth > MAX_DEPTH) r->damaged = true;
    index_folder *folder = arena_take(r->memory, sizeof(*folder));
    *folder = (index_folder){.parent = parent, .name = ""};
    uint8_t flags = 0;
    get_bytes(r, &flags, 1);
    folder->flags = flags & SAVED_FLAGS;
    folder->name = get_text(r);
    folder->inode = get_number(r);
    folder->plain = get_number(r);
    uint64_t files = get_number(r), children = get_number(r), left = (uint64_t)(r->end - r->position);
    // Every file and folder takes more than one byte, so larger counts are damage.
    if (r->damaged || files > left || children > left) { r->damaged = true; return folder; }
    folder->file_count = (uint32_t)files;
    if (files) folder->files = arena_take(r->memory, files * sizeof(*folder->files));
    for (uint64_t i = 0; i < files; i++) {
        uint64_t key = get_number(r), size = get_number(r);
        const char *name = get_text(r);
        folder->files[i] = (index_file){key, size, name, *name ? get_number(r) : 0};
    }
    index_folder **last = &folder->children;
    for (uint64_t i = 0; i < children && !r->damaged; i++) {
        *last = get_folder(r, folder, depth + 1);
        last = &(*last)->next;
    }
    return folder;
}

static bool same_list(reader *r, const char *const *list) {
    for (;; list++) {
        const char *text = get_text(r);
        const char *expected = list && *list ? *list : "";
        if (r->damaged || strcmp(text, expected) != 0) return false;
        if (!*text) return true;
    }
}

disk_index *disk_index_load(
    const char *path, const char *const *roots, const char *const *skip_paths, uint64_t minimum) {
    int descriptor = open(path, O_RDONLY | O_CLOEXEC);
    struct stat info;
    if (descriptor < 0) return NULL;
    void *map = fstat(descriptor, &info) == 0 && info.st_size > 0
        ? mmap(NULL, (size_t)info.st_size, PROT_READ, MAP_PRIVATE, descriptor, 0) : MAP_FAILED;
    close(descriptor);
    if (map == MAP_FAILED) return NULL;

    disk_index *index = new_index(roots, skip_paths, minimum);
    index->map = map;
    index->map_size = (size_t)info.st_size;
    reader r = {.position = map, .end = (const char *)map + info.st_size, .memory = &index->memory};
    char magic[8] = {0}, end[8] = {0};
    uint64_t saved_minimum = 0;
    get_bytes(&r, magic, sizeof(magic));
    get_bytes(&r, &index->stamp, sizeof(index->stamp));
    get_bytes(&r, &saved_minimum, sizeof(saved_minimum));
    get_bytes(&r, &index->device, sizeof(index->device));
    bool ok = !r.damaged && memcmp(magic, MAGIC, sizeof(magic)) == 0 && saved_minimum == minimum
        && same_list(&r, roots) && same_list(&r, skip_paths);
    if (ok) {
        uint64_t count = get_number(&r);
        index_folder **last = &index->roots;
        for (uint64_t i = 0; i < count && !r.damaged; i++) {
            *last = get_folder(&r, NULL, 0);
            last = &(*last)->next;
        }
        get_bytes(&r, end, sizeof(end));
        ok = !r.damaged && r.position == r.end && memcmp(end, END, sizeof(end)) == 0;
    }
    // A volume that was mounted again can have another number, and a root can be replaced.
    for (const index_folder *root = index->roots; ok && root; root = root->next) {
        ok = lstat(root->name, &info) == 0 && info.st_ino == root->inode && info.st_dev == index->device;
    }
    if (ok) return index;
    disk_index_free(index);
    return NULL;
}
