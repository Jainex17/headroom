#include "schedule.h"
#include <stdio.h>

enum { kDay = 24 * 60, kWeek = 7 * kDay };

bool hr_schedule_read(const char *text, HRSchedule *out) {
    int paused;
    if (!text || sscanf(text, "%d %d %d %d", &out->days, &out->from, &out->to, &paused) != 4) return false;
    out->paused = paused != 0;
    return out->days > 0 && out->days < 128 && out->from >= 0 && out->from < kDay && out->to >= 0 && out->to < kDay;
}

bool hr_schedule_covers(HRSchedule s, int weekday, int minute) {
    if (s.paused) return false;
    bool today = s.days >> weekday & 1, yesterday = s.days >> (weekday + 6) % 7 & 1;
    if (s.from < s.to) return today && minute >= s.from && minute < s.to;
    return (today && minute >= s.from) || (yesterday && minute < s.to);
}

static bool any(const HRSchedule *schedules, int count, int minute) {
    for (int i = 0; i < count; i++) if (hr_schedule_covers(schedules[i], minute / kDay, minute % kDay)) return true;
    return false;
}

int hr_schedule_next_change(const HRSchedule *schedules, int count, int weekday, int minute) {
    int start = weekday * kDay + minute;
    bool now = any(schedules, count, start);
    for (int step = 1; step <= kWeek; step++) if (any(schedules, count, (start + step) % kWeek) != now) return step;
    return -1;
}
