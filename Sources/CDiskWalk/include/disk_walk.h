#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// Reads many folders at once. Almost all the time goes to waiting for the disk, so eight threads
// finish several times sooner than one and use about the same CPU time.
// Every list of strings here ends with NULL.

// MARK: Progress and cancelling

typedef struct walk_control walk_control;
walk_control *walk_control_create(void);
void walk_control_free(walk_control *control);
void walk_control_cancel(walk_control *control);
bool walk_control_is_cancelled(const walk_control *control);
uint64_t walk_control_files(const walk_control *control);
uint64_t walk_control_bytes(const walk_control *control);

// MARK: Index of every folder

typedef struct disk_index disk_index;

/// Reads every folder under the roots. Does not follow links or enter other volumes.
/// Files of at least `minimum` bytes are kept by name.
disk_index *disk_index_scan(
    const char *const *roots, const char *const *skip_paths, uint64_t minimum, walk_control *control);
/// NULL when the file is missing, damaged, or was made with other roots, skipped paths or minimum.
disk_index *disk_index_load(
    const char *file, const char *const *roots, const char *const *skip_paths, uint64_t minimum);
bool disk_index_save(const disk_index *index, const char *file);
void disk_index_free(disk_index *index);

/// Reads these folders again, and new folders inside them. `deep` also reads all their old subfolders.
void disk_index_refresh(
    disk_index *index, const char *const *folders, const bool *deep, size_t count, walk_control *control);

/// The place in the log of changes up to which the index is right, and when the last full scan ran.
typedef struct {
    uint64_t event;
    int64_t full_scan;
    char log_id[40];
} index_stamp;
index_stamp disk_index_stamp(const disk_index *index);
void disk_index_set_stamp(disk_index *index, index_stamp stamp);

typedef struct scan_node {
    /// The whole path for a root, otherwise the last part of it.
    char *name;
    uint64_t size;
    /// Total of the items in this folder that are too small to list.
    uint64_t smaller;
    uint64_t inode;
    int32_t device;
    bool is_folder;
    struct scan_node *children, *next;
} scan_node;

/// A list with one tree per root that exists, holding everything of at least the index's minimum size.
/// Files that share blocks, as hard links or APFS clones, count once: for the first root that has them,
/// then for the oldest folder. So the result does not depend on the order in which threads finished.
scan_node *disk_index_summary(disk_index *index, uint64_t *unreadable, bool *skipped);
void scan_node_free(scan_node *node);

// MARK: Log of changes that macOS keeps

typedef struct {
    char **folders;
    /// True when macOS lost details, so everything below the folder has to be read.
    bool *deep;
    size_t count;
    /// Continue from here next time.
    uint64_t event;
} folder_changes;

uint64_t current_change_event(void);
/// Changes when macOS starts a new log. False when this volume has none.
bool change_log_id(const char *path, char id[40]);
/// False when the log cannot be trusted or takes longer than `seconds`. Then only a full scan is right.
bool changes_since(uint64_t event, const char *const *roots, double seconds, folder_changes *changes);
void folder_changes_free(folder_changes *changes);

// MARK: Single folders

typedef struct {
    const char *path;
    /// Leave out blocks shared with APFS clones. That needs more disk reads.
    bool private_only;
    /// Results. A file with several hard links counts only when all its links are in this folder.
    uint64_t bytes;
    /// When the newest file changed, in seconds since 1970. Zero when there are no files.
    int64_t newest_change;
} folder_measure;

/// Folders with a name in `skip_names` are left out.
void measure_folders(folder_measure *folders, size_t count, const char *const *skip_names);

typedef void (*found_folder_handler)(void *context, const char *path);

/// Finds folders with one of these names. Does not look inside a match, a hidden folder or another volume.
void find_folders(
    const char *root, int depth, const char *const *names, found_folder_handler handler, void *context);
