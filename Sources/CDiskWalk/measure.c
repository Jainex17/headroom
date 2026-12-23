#include "walk.h"
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct { size_t root; char path[]; } item;

typedef struct {
    folder_measure *folders;
    const char *const *skip_names;
    pthread_mutex_t lock;
    /// Per folder, from inode to links not seen yet (high 16 bits) and size.
    table *links;
} measuring;

typedef struct {
    measuring *m;
    const item *folder;
    uint64_t bytes;
    int64_t newest;
    void **subfolders;
    size_t count, capacity;
} listing;

static item *new_item(size_t root, const char *folder, const char *name) {
    size_t first = strlen(folder), second = name ? strlen(name) + 1 : 0;
    if (first + second >= MAXPATHLEN) return NULL;
    item *made = malloc(sizeof(*made) + first + second + 1);
    if (!made) abort();
    made->root = root;
    memcpy(made->path, folder, first + 1);
    if (name) {
        made->path[first] = '/';
        memcpy(made->path + first + 1, name, second);
    }
    return made;
}

static void take(void *context, const entry *e) {
    listing *l = context;
    if (e->is_folder) {
        item *made = contains(l->m->skip_names, e->name) ? NULL : new_item(l->folder->root, l->folder->path, e->name);
        if (!made) return;
        if (l->count == l->capacity) {
            l->capacity = l->capacity ? l->capacity * 2 : 16;
            l->subfolders = realloc(l->subfolders, l->capacity * sizeof(*l->subfolders));
            if (!l->subfolders) abort();
        }
        l->subfolders[l->count++] = made;
        return;
    }
    if (e->changed > l->newest) l->newest = e->changed;
    if (e->links < 2) { l->bytes += e->size; return; }
    pthread_mutex_lock(&l->m->lock);
    table_entry *link = table_find(&l->m->links[l->folder->root], e->inode);
    if (link) {
        if (link->value == 0) link->value = ((uint64_t)MIN(e->links, 0xffff) << 48) | (e->size & 0xffffffffffffull);
        link->value -= 1ull << 48;
        if (link->value >> 48 == 0) {
            // The last link is here too, so deleting this folder frees the file.
            l->bytes += link->value;
            link->value = 0xffffull << 48;
        }
    }
    pthread_mutex_unlock(&l->m->lock);
}

static void measure(work_queue *queue, void *work, char *buffer, arena *memory) {
    listing l = {.m = queue->context, .folder = work};
    int folder = open(l.folder->path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (folder >= 0) {
        read_entries(folder, l.m->folders[l.folder->root].private_only, buffer, take, &l);
        close(folder);
        queue_add(queue, l.subfolders, l.count);
        folder_measure *result = &l.m->folders[l.folder->root];
        pthread_mutex_lock(&l.m->lock);
        result->bytes += l.bytes;
        if (l.newest > result->newest_change) result->newest_change = l.newest;
        pthread_mutex_unlock(&l.m->lock);
    }
    free(l.subfolders);
    free(work);
}

void measure_folders(folder_measure *folders, size_t count, const char *const *skip_names) {
    if (count == 0) return;
    measuring m = {.folders = folders, .skip_names = skip_names, .links = calloc(count, sizeof(table))};
    if (!m.links) return;
    pthread_mutex_init(&m.lock, NULL);
    work_queue queue = {.handle = measure, .context = &m};
    queue_start(&queue);
    for (size_t i = count; i-- > 0;) {
        folders[i].bytes = 0;
        folders[i].newest_change = 0;
        void *root = new_item(i, folders[i].path, NULL);
        if (root) queue_add(&queue, &root, 1);
    }
    queue_run(&queue);
    for (size_t i = 0; i < count; i++) free(m.links[i].entries);
    free(m.links);
    pthread_mutex_destroy(&m.lock);
}

static void find_in(
    const char *folder, dev_t device, int depth, const char *const *names, found_folder_handler handler, void *context) {
    struct stat info;
    if (lstat(folder, &info) != 0 || info.st_dev != device) return;
    DIR *stream = opendir(folder);
    if (!stream) return;
    struct dirent *entry;
    char path[MAXPATHLEN];
    while ((entry = readdir(stream))) {
        if (entry->d_type != DT_DIR || strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
        if (snprintf(path, sizeof(path), "%s/%s", folder, entry->d_name) >= (int)sizeof(path)) continue;
        if (contains(names, entry->d_name)) handler(context, path);
        else if (entry->d_name[0] != '.' && depth > 1) find_in(path, device, depth - 1, names, handler, context);
    }
    closedir(stream);
}

void find_folders(
    const char *root, int depth, const char *const *names, found_folder_handler handler, void *context) {
    struct stat info;
    if (lstat(root, &info) == 0) find_in(root, info.st_dev, depth, names, handler, context);
}
