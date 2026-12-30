// Put in front of the system's clock and queues, so that time in the recorder only goes on when it says so, and everything runs on one thread, in
// the same order each time.
#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
#include <stdlib.h>
#include <sys/time.h>
#include <time.h>

#define INSTEAD(mine, theirs) \
    __attribute__((used, section("__DATA,__interpose"))) static struct { const void *a, *b; } instead_##theirs = {(const void *)&mine, (const void *)&theirs};
#define SECOND 1000000000LL
#define BEGAN (1790000000LL * SECOND)

static long long now = 1000 * SECOND;

static long long time_of(clockid_t clock) { return now + (clock == CLOCK_REALTIME ? BEGAN : 0); }
static int get_time(clockid_t clock, struct timespec *t) {
    long long ns = time_of(clock);
    *t = (struct timespec){ns / SECOND, ns % SECOND};
    return 0;
}
static uint64_t get_time_ns(clockid_t clock) { return time_of(clock); }
static double absolute(void) { return (double)(BEGAN / SECOND - 978307200) + (double)now / SECOND; }
static int time_of_day(struct timeval *t, void *zone) {
    (void)zone;
    *t = (struct timeval){(BEGAN + now) / SECOND, (BEGAN + now) % SECOND / 1000};
    return 0;
}
INSTEAD(get_time, clock_gettime)
INSTEAD(get_time_ns, clock_gettime_nsec_np)
INSTEAD(absolute, CFAbsoluteTimeGetCurrent)
INSTEAD(time_of_day, gettimeofday)

// What Swift gives to Dispatch: jobs for the main actor and for any thread, functions, and timers.
struct item { enum { function, any, on_main } kind; long long at; void *what; void (*work)(void *); struct item *next; };
static struct item *first, *last, *timers;

static struct item *item(int kind, void *what, dispatch_function_t work) {
    struct item *i = calloc(1, sizeof *i);
    i->kind = kind; i->what = what; i->work = work;
    return i;
}
static void add(struct item *i) {
    i->next = NULL;
    if (last) last->next = i; else first = i;
    last = i;
}
static void later(dispatch_time_t when, dispatch_queue_t queue, void *what, dispatch_function_t work) {
    (void)queue;
    struct item *i = item(function, what, work);
    // Either from the wall clock, or in ticks of the processor, 24 for a microsecond.
    long long at = when >> 62 == 3 ? -(long long)when - BEGAN : (long long)((when & ~(1ULL << 63)) * 125 / 3);
    i->at = (at + 500000) / 1000000 * 1000000;
    i->next = timers;
    timers = i;
}
static void soon(dispatch_queue_t queue, void *what, dispatch_function_t work) { (void)queue; add(item(function, what, work)); }
extern void dispatch_async_swift_job(dispatch_queue_t queue, void *job, unsigned priority);
static void job(dispatch_queue_t queue, void *what, unsigned priority) {
    (void)priority;
    add(item(queue == dispatch_get_main_queue() ? on_main : any, what, NULL));
}
INSTEAD(later, dispatch_after_f)
INSTEAD(soon, dispatch_async_f)
INSTEAD(job, dispatch_async_swift_job)

struct executor { void *a, *b; };
extern void swift_job_run(void *job, struct executor on) __attribute__((swiftcall));
extern struct executor swift_task_getMainExecutor(void) __attribute__((swiftcall));

static void run(void) {
    while (first) {
        struct item *i = first;
        first = i->next;
        if (!first) last = NULL;
        if (i->kind == function) i->work(i->what); else swift_job_run(i->what, i->kind == on_main ? swift_task_getMainExecutor() : (struct executor){0, 0});
        free(i);
    }
}

/// Everything there is to do, and then what the time brings, one timer after the other, until so many milliseconds.
void recorder_run_until(long long ms) {
    run();
    while (1) {
        struct item **next = NULL;
        for (struct item **p = &timers; *p; p = &(*p)->next) if ((*p)->at <= ms * 1000000 && (!next || (*p)->at <= (*next)->at)) next = p;
        if (!next) break;
        struct item *i = *next;
        *next = i->next;
        if (i->at > now) now = i->at;
        add(i);
        run();
    }
    if (ms * 1000000 > now) now = ms * 1000000;
}
