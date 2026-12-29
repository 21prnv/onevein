// mac.sh loads this into both apps. It scrolls the list with the same wheel events, 120 a second, and notes how
// much processor and graphics time the app used and how many frames it finished.
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <objc/runtime.h>
#include <sys/resource.h>
#include <sys/sysctl.h>
#include <libproc.h>
#include <os/lock.h>

static FILE *out;
static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
static double gpu, first, stamps[200000];
static int frames;

static double now(void) { struct timespec t; clock_gettime(CLOCK_REALTIME, &t); return t.tv_sec + t.tv_nsec / 1e9; }
static double born(void) {
    struct kinfo_proc k; size_t n = sizeof k; int m[] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()};
    sysctl(m, 4, &k, &n, 0, 0); return k.kp_proc.p_starttime.tv_sec + k.kp_proc.p_starttime.tv_usec / 1e6;
}
static double cpu(void) { struct rusage r; getrusage(RUSAGE_SELF, &r);
    return r.ru_utime.tv_sec + r.ru_stime.tv_sec + (r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6; }
static double memory(void) { struct rusage_info_v4 r; proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&r); return r.ri_phys_footprint / 1048576.0; }

static void frame(void) {
    double t = now();
    os_unfair_lock_lock(&lock);
    if (!first) { first = t; fprintf(out, "first_frame_ms %.0f\n", (t - born()) * 1000); fflush(out); }
    if (frames < 200000) stamps[frames++] = t;
    os_unfair_lock_unlock(&lock);
}

/// Every Metal command buffer of the app reports how long the graphics card worked on it.
static void watch(Class c) {
    Method m = class_getInstanceMethod(c, @selector(commit));
    void (*old)(id, SEL) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id<MTLCommandBuffer> b) {
        [b addCompletedHandler:^(id<MTLCommandBuffer> d) {
            double t = d.GPUEndTime - d.GPUStartTime;
            os_unfair_lock_lock(&lock); gpu += t; os_unfair_lock_unlock(&lock);
        }];
        old(b, @selector(commit));
    }));
}

static NSWindow *window(void) { for (NSWindow *w in NSApp.windows) if (w.visible && w.frame.size.height > 300) return w; return nil; }

/// Wheel events of the probe are over the middle of the list, whatever window macOS thinks they belong to.
static void aim(void) {
    Method l = class_getInstanceMethod(NSEvent.class, @selector(locationInWindow));
    NSPoint (*place)(id, SEL) = (void *)method_getImplementation(l);
    method_setImplementation(l, imp_implementationWithBlock(^NSPoint(NSEvent *me) {
        return me.type == NSEventTypeScrollWheel ? NSMakePoint(210, 260) : place(me, @selector(locationInWindow)); }));
    Method m = class_getInstanceMethod(NSEvent.class, @selector(window));
    id (*win)(id, SEL) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^id(NSEvent *me) {
        return me.type == NSEventTypeScrollWheel ? window() : win(me, @selector(window)); }));
}

/// One wheel event, put in the app's queue.
static void wheel(int dy) {
    CGEventRef e = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 1, dy);
    CGEventSetIntegerValueField(e, kCGScrollWheelEventIsContinuous, 1);
    NSEvent *n = [NSEvent eventWithCGEvent:e];
    // Blood reads the queue itself. Flutter lets macOS do that, which hands the event to the window.
    if (getenv("PROBE_DIRECT")) [window() sendEvent:n]; else [NSApp postEvent:n atStart:NO];
    CFRelease(e);
}

static int order(const void *a, const void *b) { double x = *(double *)a - *(double *)b; return x < 0 ? -1 : x > 0; }

static void scroll(void) {
    static int sent; static double c0, g0, t0; static int f0;
    double run = atof(getenv("PROBE_SECONDS") ?: "8");
    c0 = cpu(); t0 = now(); os_unfair_lock_lock(&lock); g0 = gpu; f0 = frames; os_unfair_lock_unlock(&lock);
    dispatch_source_t s = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(s, DISPATCH_TIME_NOW, NSEC_PER_SEC / 120, 0);
    dispatch_source_set_event_handler(s, ^{
        if (now() - t0 < run) { sent++; wheel(-atoi(getenv("PROBE_STEP") ?: "24")); return; }
        dispatch_source_cancel(s);
        double c = cpu() - c0, t = now() - t0;
        os_unfair_lock_lock(&lock); double g = gpu - g0; int n = frames - f0; os_unfair_lock_unlock(&lock);
        double *gaps = malloc(sizeof(double) * n);
        for (int i = 1; i < n; i++) gaps[i - 1] = stamps[f0 + i] - stamps[f0 + i - 1];
        qsort(gaps, n - 1, sizeof(double), order);
        int late = 0; for (int i = 0; i < n - 1; i++) late += gaps[i] > 0.0125;
        fprintf(out, "scroll events %d frames %d fps %.1f cpu_ms_per_frame %.3f gpu_ms_per_frame %.3f gap_mid %.2f gap_99 %.2f late %d\n",
                sent, n, n / t, c * 1000 / n, g * 1000 / n, gaps[n / 2] * 1000, gaps[(int)(n * 0.99)] * 1000, late);
        fprintf(out, "memory_after_mb %.1f\n", memory()); fflush(out);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ dispatch_source_cancel(s); fprintf(out, "done\n"); fflush(out); _exit(0); });
    });
    dispatch_activate(s);
}

/// Shows the window on the space in use, in a corner, without taking the keyboard.
static void show(void) {
    NSWindow *w = window();
    if (!w) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ show(); }); return; }
    w.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    w.level = NSFloatingWindowLevel;
    NSRect v = NSScreen.mainScreen.visibleFrame;
    [w setFrameOrigin:NSMakePoint(NSMaxX(v) - w.frame.size.width - 10, v.origin.y + 10)];
    [w orderFrontRegardless];
}

__attribute__((constructor)) static void start(void) {
    const char *path = getenv("PROBE_OUT"); if (!path) return;
    out = fopen(path, "a");
    unsetenv("DYLD_INSERT_LIBRARIES");
    // A frame of a Metal layer (OneVein).
    aim();
    BOOL quick = getenv("PROBE_START") != NULL;
    if (!quick) {
        id<MTLDevice> d = MTLCreateSystemDefaultDevice();
        id<MTLCommandBuffer> b = [[d newCommandQueue] commandBuffer];
        watch([b class]);
    }
    dispatch_async(dispatch_get_main_queue(), ^{ show(); });
    if (quick) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        fprintf(out, "frames %d cpu_ms %.0f\n", frames, cpu() * 1000); fprintf(out, "done\n"); fflush(out); _exit(0);
    });
    Class dr = NSClassFromString(@"CAMetalDrawable");
    for (NSString *name in @[@"present", @"presentAtTime:", @"presentAfterMinimumDuration:"]) {
        SEL s = NSSelectorFromString(name); Method m = class_getInstanceMethod(dr, s); if (!m) { fprintf(out, "no %s\n", name.UTF8String); continue; }
        if ([name isEqual:@"present"]) { void (*old)(id, SEL) = (void *)method_getImplementation(m);
            method_setImplementation(m, imp_implementationWithBlock(^(id me) { frame(); old(me, s); })); }
        else { void (*old)(id, SEL, double) = (void *)method_getImplementation(m);
            method_setImplementation(m, imp_implementationWithBlock(^(id me, double t) { frame(); old(me, s, t); })); }
    }
    // A frame of a plain layer that shows a picture in memory (Flutter on a Mac).
    Method m = class_getInstanceMethod(CALayer.class, @selector(setContents:));
    void (*old)(id, SEL, id) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(CALayer *me, id c) {
        if (c && CFGetTypeID((__bridge CFTypeRef)c) == IOSurfaceGetTypeID() && me.bounds.size.height > 300) frame();
        old(me, @selector(setContents:), c);
    }));
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        NSWindow *w = window();
        fprintf(out, "memory_mb %.1f frames_so_far %d cpu_start_ms %.0f\n", memory(), frames, cpu() * 1000); fflush(out);
        scroll();
    });
}
