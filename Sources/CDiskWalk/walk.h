// Shared by the files of this target only.
#pragma once
#include "disk_walk.h"
#include <pthread.h>
#include <stdatomic.h>
#include <sys/types.h>

struct walk_control {
    atomic_bool cancelled;
    atomic_ullong files, bytes;
};

bool contains(const char *const *names, const char *name);

// MARK: Reading one folder

typedef struct {
    const char *name;
    uint64_t inode, size;
    int64_t changed;
    uint32_t links;
    bool is_folder;
} entry;

/// Calls `handle` for every entry, except folders on other volumes. False when macOS did not allow reading it all.
bool read_entries(int folder, bool private_only, char *buffer, void (*handle)(void *context, const entry *e), void *context);

// MARK: Memory that is freed all at once

typedef struct arena_block { struct arena_block *next; } arena_block;
typedef struct { arena_block *blocks; char *position; size_t left; } arena;
void *arena_take(arena *a, size_t size);
char *arena_string(arena *a, const char *text, size_t length);
void arena_free(arena *a);

// MARK: Threads that share one list of work

typedef struct work_queue {
    void (*handle)(struct work_queue *queue, void *item, char *buffer, arena *memory);
    void *context;
    pthread_mutex_t lock;
    pthread_cond_t changed;
    void **items;
    size_t count, capacity, working;
    /// All threads leave their memory here at the end.
    arena memory;
} work_queue;

/// Call before `queue_run` or from a handler.
void queue_add(work_queue *queue, void *const *items, size_t count);
void queue_start(work_queue *queue);
/// Returns when no work is left.
void queue_run(work_queue *queue);

// MARK: Table from key to a number

typedef struct { uint64_t key, value; } table_entry;
typedef struct { table_entry *entries; size_t count, capacity; } table;
/// The entry for this key, made with value 0 if it is new. NULL when out of memory. Keys are never 0.
table_entry *table_find(table *t, uint64_t key);
