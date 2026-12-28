#ifndef HEADROOM_SCHEDULE_H
#define HEADROOM_SCHEDULE_H
#include <stdbool.h>

// Used by the menu bar part, which is Objective-C, and by the Swift windows.

/// A time of the week to keep the Mac awake. `from` and `to` are minutes after midnight.
/// When `to` is not later than `from`, it ends on the next day.
typedef struct {
    /// Bit 0 is Sunday.
    int days;
    int from, to;
    bool paused;
} HRSchedule;

/// Reads "<days> <from> <to> <1 if paused>", the way the settings store it.
bool hr_schedule_read(const char *text, HRSchedule *out);

/// True when the schedule covers this minute. `weekday` 0 is Sunday.
bool hr_schedule_covers(HRSchedule schedule, int weekday, int minute);

/// Minutes until a schedule starts or ends, or -1 when that never happens.
int hr_schedule_next_change(const HRSchedule *schedules, int count, int weekday, int minute);
#endif
