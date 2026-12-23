#include "disk_walk.h"
#include <CoreServices/CoreServices.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

typedef struct { char *path; bool deep; } change;

typedef struct {
    change *list;
    size_t count, capacity;
    uint64_t event;
    bool finished, broken;
    dispatch_semaphore_t done;
} replay;

uint64_t current_change_event(void) { return FSEventsGetCurrentEventId(); }

bool change_log_id(const char *path, char id[40]) {
    struct stat info;
    memset(id, 0, 40);
    if (stat(path, &info) != 0) return false;
    CFUUIDRef uuid = FSEventsCopyUUIDForDevice(info.st_dev);
    if (!uuid) return false;
    CFStringRef text = CFUUIDCreateString(NULL, uuid);
    bool ok = text && CFStringGetCString(text, id, 40, kCFStringEncodingUTF8);
    if (text) CFRelease(text);
    CFRelease(uuid);
    return ok;
}

static void receive(
    ConstFSEventStreamRef stream, void *context, size_t count, void *data,
    const FSEventStreamEventFlags *flags, const FSEventStreamEventId *ids) {
    replay *r = context;
    char **paths = data;
    for (size_t i = 0; i < count; i++) {
        if (flags[i] & kFSEventStreamEventFlagHistoryDone) {
            r->finished = true;
            dispatch_semaphore_signal(r->done);
            continue;
        }
        if (flags[i] & (kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped)) {
            r->broken = true;
            dispatch_semaphore_signal(r->done);
            return;
        }
        // Only numbers macOS delivered are safe to continue from. The newest number of all can belong
        // to a change that is still on its way, and that change would be lost.
        if (ids[i] > r->event) r->event = ids[i];
        if (r->count == r->capacity) {
            r->capacity = r->capacity ? r->capacity * 2 : 256;
            r->list = realloc(r->list, r->capacity * sizeof(*r->list));
            if (!r->list) abort();
        }
        char *path = strdup(paths[i]);
        if (!path) abort();
        size_t length = strlen(path);
        while (length > 1 && path[length - 1] == '/') path[--length] = 0;
        r->list[r->count++] = (change){path, (flags[i] & kFSEventStreamEventFlagMustScanSubDirs) != 0};
    }
}

static int by_path(const void *a, const void *b) { return strcmp(((const change *)a)->path, ((const change *)b)->path); }

bool changes_since(uint64_t event, const char *const *roots, double seconds, folder_changes *changes) {
    *changes = (folder_changes){0};
    // A log that is behind our number was started again. Zero would mean "everything".
    if (event == 0 || event > current_change_event()) return false;
    CFMutableArrayRef paths = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    for (; *roots; roots++) {
        CFStringRef path = CFStringCreateWithFileSystemRepresentation(NULL, *roots);
        if (path) { CFArrayAppendValue(paths, path); CFRelease(path); }
    }
    replay r = {.event = event, .done = dispatch_semaphore_create(0)};
    FSEventStreamContext context = {.info = &r};
    FSEventStreamRef stream = FSEventStreamCreate(NULL, receive, &context, paths, event, 0, kFSEventStreamCreateFlagNoDefer);
    CFRelease(paths);
    dispatch_queue_t queue = dispatch_queue_create("headroom.changes", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_USER_INITIATED, 0));
    bool started = false;
    if (stream) {
        FSEventStreamSetDispatchQueue(stream, queue);
        started = FSEventStreamStart(stream);
        if (started) {
            dispatch_semaphore_wait(r.done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)));
            // Changes from a moment ago arrive just after the history. 50 ms was enough in tests.
            usleep(100 * 1000);
            FSEventStreamFlushSync(stream);
            FSEventStreamStop(stream);
        }
        FSEventStreamInvalidate(stream);
        FSEventStreamRelease(stream);
    }
    dispatch_sync(queue, ^{});
    dispatch_release(queue);
    dispatch_release(r.done);

    if (started && r.finished && !r.broken) {
        qsort(r.list, r.count, sizeof(*r.list), by_path);
        changes->folders = calloc(r.count + 1, sizeof(char *));
        changes->deep = calloc(r.count + 1, sizeof(bool));
        if (!changes->folders || !changes->deep) abort();
        for (size_t i = 0; i < r.count; i++) {
            if (changes->count && strcmp(changes->folders[changes->count - 1], r.list[i].path) == 0) {
                changes->deep[changes->count - 1] |= r.list[i].deep;
                free(r.list[i].path);
            } else {
                changes->folders[changes->count] = r.list[i].path;
                changes->deep[changes->count++] = r.list[i].deep;
            }
        }
        changes->event = r.event;
        free(r.list);
        return true;
    }
    for (size_t i = 0; i < r.count; i++) free(r.list[i].path);
    free(r.list);
    return false;
}

void folder_changes_free(folder_changes *changes) {
    for (size_t i = 0; i < changes->count; i++) free(changes->folders[i]);
    free(changes->folders);
    free(changes->deep);
    *changes = (folder_changes){0};
}
