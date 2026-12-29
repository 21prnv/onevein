// What the app gets from macOS and iOS, and what it asks of them. Both platforms compile this file.
//
// A message is a name with some parts: how many parts, then the length and the bytes of each, as in
// framework/vein/wire.blood. Everything here runs on the main thread, except `tell`.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import "box.h"
#import "photo.h"
#import "place.h"
#import "remind.h"
#include <TargetConditionals.h>
#include <fcntl.h>
#include <objc/runtime.h>
#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#else
#import <AppKit/AppKit.h>
#endif

/// Messages on their way to the app.
static NSMutableData *waiting;

static void put(NSMutableData *out, NSUInteger n) {
    uint32_t little = CFSwapInt32HostToLittle((uint32_t)n);
    [out appendBytes:&little length:4];
}

/// Packs strings and data into one message.
static NSData *pack(NSArray *parts) {
    NSMutableData *out = [NSMutableData data];
    put(out, parts.count);
    for (id part in parts) {
        NSData *bytes = [part isKindOfClass:NSData.class] ? part : [part dataUsingEncoding:NSUTF8StringEncoding];
        put(out, bytes.length);
        [out appendData:bytes];
    }
    return out;
}

static bool take(const uint8_t *p, size_t n, size_t *at, uint32_t *out) {
    if (n - *at < 4) return false;
    memcpy(out, p + *at, 4);
    *out = CFSwapInt32LittleToHost(*out);
    *at += 4;
    return true;
}

static NSString *text(NSArray<NSData *> *parts, NSUInteger i) {
    return i < parts.count ? [[NSString alloc] initWithData:parts[i] encoding:NSUTF8StringEncoding] ?: @"" : @"";
}

/// Makes the app read `waiting`.
static void wake(void) {
#if TARGET_OS_IPHONE
    [NSNotificationCenter.defaultCenter postNotificationName:@"OneVeinWake" object:nil];
#else
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0
                                       timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0] atStart:NO];
#endif
}

/// Sends a message to the app. Any thread may call it.
static void tell(NSArray *parts) {
    NSData *message = pack(parts);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!waiting) waiting = [NSMutableData data];
        [waiting appendData:message];
        wake();
    });
}

static NSArray *look(void) {
#if TARGET_OS_IPHONE
    BOOL dark = UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
#else
    BOOL dark = [[NSUserDefaults.standardUserDefaults stringForKey:@"AppleInterfaceStyle"] isEqualToString:@"Dark"];
#endif
    return @[@"look", dark ? @"dark" : @"light"];
}

/// What `Env.save` keeps, under this one name in the app's defaults.
static NSString *const KEPT = @"OneVein";

/// One message for each thing the app saved.
static NSData *kept(void) {
    NSMutableData *out = [NSMutableData data];
    NSDictionary *all = [NSUserDefaults.standardUserDefaults dictionaryForKey:KEPT];
    for (NSString *key in all) {
        if ([all[key] isKindOfClass:NSString.class]) [out appendData:pack(@[@"kept", key, all[key]])];
    }
    return out;
}

static void keep(NSString *key, NSString *value) {
    NSMutableDictionary *all = [[NSUserDefaults.standardUserDefaults dictionaryForKey:KEPT] mutableCopy] ?: [NSMutableDictionary dictionary];
    all[key] = value;
    [NSUserDefaults.standardUserDefaults setObject:all forKey:KEPT];
}

/// How long a server may stay silent, in seconds. The other platforms use the same time.
static const NSTimeInterval PATIENCE = 30;

/// The requests that still run, by their number.
static NSMutableDictionary<NSString *, NSURLSessionTask *> *asked;

/// Requests keep no cookies and no copies, as on the other platforms.
static NSURLSession *session(void) {
    static NSURLSession *one;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *how = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        how.timeoutIntervalForRequest = PATIENCE;
        how.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
        how.HTTPShouldSetCookies = NO;
        how.URLCache = nil;
        asked = [NSMutableDictionary dictionary];
        one = [NSURLSession sessionWithConfiguration:how delegate:nil delegateQueue:NSOperationQueue.mainQueue];
    });
    return one;
}

/// Why no answer came, as `Env.trouble` knows it.
static NSString *why(NSError *error) {
    switch (error.code) {
        case NSURLErrorNotConnectedToInternet: case NSURLErrorDataNotAllowed: case NSURLErrorInternationalRoamingOff: return @"offline";
        case NSURLErrorTimedOut: return @"slow";
        default: return @"";
    }
}

/// Sends a request. Its parts are its number, method, address and body, the name of a photo to send in place
/// of the body, then names and values of headers.
static void ask(NSArray<NSData *> *parts) {
    NSString *n = text(parts, 1), *method = text(parts, 2);
    NSURL *url = [NSURL URLWithString:text(parts, 3)];
    if (![@[@"https", @"http"] containsObject:url.scheme.lowercaseString ?: @""]) {
        NSLog(@"OneVein: %@ is not a web address", text(parts, 3));
        tell(@[@"answer", n, @"0", @"", @""]);
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = method;
    NSData *body = parts[4];
    NSString *photo = text(parts, 5);
    if (photo.length) {
        NSURL *file = onevein_photo_file(photo);
        body = file ? [NSData dataWithContentsOfURL:file] : nil;
        if (!body) { tell(@[@"answer", n, @"0", @"no photo", @""]); return; }
    }
    if (body.length && ![method isEqualToString:@"GET"]) request.HTTPBody = body;
    for (NSUInteger i = 6; i + 1 < parts.count; i += 2) [request setValue:text(parts, i + 1) forHTTPHeaderField:text(parts, i)];
    NSURLSessionTask *task = [session() dataTaskWithRequest:request completionHandler:^(NSData *back, NSURLResponse *answer, NSError *error) {
        [asked removeObjectForKey:n];
        if (error.code == NSURLErrorCancelled) return;
        if (error) NSLog(@"OneVein: no answer from %@: %@", url.host, error.localizedDescription);
        NSInteger status = error ? 0 : ((NSHTTPURLResponse *)answer).statusCode;
        tell(@[@"answer", n, @(status).stringValue, error ? why(error) : @"", error || !back ? NSData.data : back]);
    }];
    asked[n] = task;
    [task resume];
}

/// The pictures that still load, by their number.
static NSMutableDictionary<NSString *, NSURLSessionTask *> *wanted;

/// Pictures stay on the disk for as long as the server says, up to 200 MB.
static NSURLSession *pictures(void) {
    static NSURLSession *one;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *how = NSURLSessionConfiguration.defaultSessionConfiguration;
        how.timeoutIntervalForRequest = PATIENCE;
        how.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
        how.HTTPShouldSetCookies = NO;
        NSURL *folder = [[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject
            URLByAppendingPathComponent:[NSString stringWithFormat:@"%@/pictures", NSBundle.mainBundle.bundleIdentifier ?: @"onevein"]];
        how.URLCache = [[NSURLCache alloc] initWithMemoryCapacity:8 << 20 diskCapacity:200 << 20 directoryURL:folder];
        wanted = [NSMutableDictionary dictionary];
        one = [NSURLSession sessionWithConfiguration:how];
    });
    return one;
}

/// Decodes a picture and fits it in `*w` x `*h` pixels, or cuts it to them. A smaller picture keeps its
/// size, and makes `*w` and `*h` smaller. Returns red, green, blue and alpha, or nil.
static NSData *cut(NSData *file, size_t *w, size_t *h, BOOL inside) {
    if (!file.length) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)file, NULL);
    if (!source) return nil;
    NSDictionary *about = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    double wide = [about[(id)kCGImagePropertyPixelWidth] doubleValue], high = [about[(id)kCGImagePropertyPixelHeight] doubleValue];
    // A camera can store a picture on its side.
    if ([about[(id)kCGImagePropertyOrientation] intValue] >= 5) { double t = wide; wide = high; high = t; }
    if (wide < 1 || high < 1) { CFRelease(source); return nil; }
    double k = inside ? MIN(*w / wide, *h / high) : MAX(*w / wide, *h / high);
    if (k > 1) {
        *w = MAX(1, round(*w / k));
        *h = MAX(1, round(*h / k));
        k = 1;
    }
    CGImageRef small = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)@{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @(ceil(MAX(wide, high) * k)),
    });
    CFRelease(source);
    if (!small) return nil;
    NSMutableData *out = [NSMutableData dataWithLength:*w * *h * 4];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef page = CGBitmapContextCreate(out.mutableBytes, *w, *h, 8, *w * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGImageAlphaInfo alpha = CGImageGetAlphaInfo(small);
    if (page) {
        CGContextSetInterpolationQuality(page, kCGInterpolationHigh);
        CGContextDrawImage(page, CGRectMake((*w - wide * k) / 2, (*h - high * k) / 2, wide * k, high * k), small);
        CGContextRelease(page);
    }
    CGImageRelease(small);
    // The renderer wants colours that are not dimmed by their alpha.
    if (inside || !(alpha == kCGImageAlphaNone || alpha == kCGImageAlphaNoneSkipLast || alpha == kCGImageAlphaNoneSkipFirst)) {
        uint8_t *p = out.mutableBytes;
        for (size_t i = 0; i < *w * *h; i++, p += 4) {
            if (p[3] == 0 || p[3] == 255) continue;
            for (int c = 0; c < 3; c++) p[c] = (uint8_t)MIN(255, (p[c] * 255 + p[3] / 2) / p[3]);
        }
    }
    return page ? out : nil;
}

/// Loads a picture for the app. Its parts are its number, where it comes from, its size in points and how
/// it fits.
static void picture(NSArray<NSData *> *parts) {
    NSString *n = text(parts, 1), *from = text(parts, 2);
#if TARGET_OS_IPHONE
    double scale = MIN(UIScreen.mainScreen.scale, 3);
#else
    double scale = NSScreen.mainScreen.backingScaleFactor ?: 2;
#endif
    size_t w = MIN(8192, ceil(text(parts, 3).doubleValue * scale)), h = MIN(8192, ceil(text(parts, 4).doubleValue * scale));
    BOOL inside = [text(parts, 5) isEqualToString:@"inside"];
    void (^show)(NSData *) = ^(NSData *file) {
        size_t wide = w, high = h;
        NSData *pixels = cut(file, &wide, &high, inside);
        if (file && !pixels) NSLog(@"OneVein: %@ is not a picture this device can read", from);
        tell(@[@"picture", n, @(pixels ? wide : 0).stringValue, @(high).stringValue, pixels ?: NSData.data]);
    };
    if ([from hasPrefix:@"https://"] || [from hasPrefix:@"http://"]) {
        NSURLSession *line = pictures();
        NSURL *url = [NSURL URLWithString:from];
        if (!url) { show(nil); return; }
        NSURLSessionTask *task = [line dataTaskWithURL:url completionHandler:^(NSData *file, NSURLResponse *answer, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{ [wanted removeObjectForKey:n]; });
            if (error.code == NSURLErrorCancelled) return;
            NSInteger status = error ? 0 : ((NSHTTPURLResponse *)answer).statusCode;
            BOOL good = status >= 200 && status < 300;
            if (!good) NSLog(@"OneVein: no picture from %@: %@", url.host, error.localizedDescription ?: @(status));
            show(good ? file : nil);
        }];
        wanted[n] = task;
        [task resume];
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *path = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:[@"assets" stringByAppendingPathComponent:from]];
        NSURL *photo = onevein_photo_file(from);
        NSData *file = photo ? [NSData dataWithContentsOfURL:photo] : [from containsString:@".."] ? nil : [NSData dataWithContentsOfFile:path];
        if (!file) NSLog(photo ? @"OneVein: %@ is not there any more" : @"OneVein: there is no %@ in the app's assets folder", from);
        show(file);
    });
}

void onevein_look_changed(void) { tell(look()); }

/// The folder where `onevein run` and the app leave things for each other. It is nil in every other app.
static NSString *live(void) {
#if TARGET_OS_IPHONE
    if (![NSBundle.mainBundle pathForResource:@"live" ofType:@"dylib"]) return nil;
    return [NSTemporaryDirectory() stringByAppendingPathComponent:@"live"];
#else
    return NSProcessInfo.processInfo.environment[@"ONEVEIN_LIVE"];
#endif
}

/// The name of the version that takes over.
static NSString *newer;

/// Waits for `onevein run` to say that there is a new version, and asks the app for its state then.
static void watch(void) {
    static dispatch_source_t source;
    NSString *folder = live();
    if (source || !folder) return;
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    int door = open(folder.fileSystemRepresentation, O_EVTONLY);
    if (door < 0) return;
    source = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)door, DISPATCH_VNODE_WRITE, dispatch_get_main_queue());
    dispatch_source_set_event_handler(source, ^{
        NSString *note = [folder stringByAppendingPathComponent:@"leave"];
        NSString *name = [NSString stringWithContentsOfFile:note encoding:NSUTF8StringEncoding error:nil];
        if (!name) return;
        [NSFileManager.defaultManager removeItemAtPath:note error:nil];
        newer = name;
        tell(@[@"leave"]);
    });
    dispatch_resume(source);
}

/// Leaves the state of the app for the version that takes over.
static void leave(NSData *state) {
    NSString *folder = live();
    if (!folder || !newer) return;
#if TARGET_OS_IPHONE
    // Nothing that was meant for the old version may reach the new one.
    for (NSURLSessionTask *task in asked.allValues) [task cancel];
    for (NSURLSessionTask *task in wanted.allValues) [task cancel];
    waiting = nil;
#else
    NSString *place = [NSString stringWithFormat:@"%@%@", NSApp.active ? @"+" : @"-", NSStringFromRect(NSApp.windows.firstObject.frame)];
    [place writeToFile:[folder stringByAppendingPathComponent:@"place"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
#endif
    [pack(@[@"state", state]) writeToFile:[folder stringByAppendingPathComponent:@"state"] atomically:YES];
#if TARGET_OS_IPHONE
    [newer writeToFile:[folder stringByAppendingPathComponent:@"current"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:@"OneVeinNew" object:nil]; });
#endif
}

#if TARGET_OS_IPHONE
/// The library with the newest version of the app.
NSString *onevein_newest(void) {
    // `leave` is there if a version came before the app was ready to hear about it.
    NSString *early = [live() stringByAppendingPathComponent:@"leave"], *current = [live() stringByAppendingPathComponent:@"current"];
    if ([NSFileManager.defaultManager fileExistsAtPath:early]) {
        [NSFileManager.defaultManager removeItemAtPath:current error:nil];
        [NSFileManager.defaultManager moveItemAtPath:early toPath:current error:nil];
    }
    NSString *name = [NSString stringWithContentsOfFile:current encoding:NSUTF8StringEncoding error:nil];
    NSString *path = name ? [live() stringByAppendingPathComponent:name] : nil;
    if (path && [NSFileManager.defaultManager fileExistsAtPath:path]) return path;
    return [NSBundle.mainBundle pathForResource:@"live" ofType:@"dylib"];
}
#else
/// Puts the window, which does not show yet, where the one of the last version is.
void onevein_place(void) {
    NSString *path = live() ? [live() stringByAppendingPathComponent:@"place"] : nil;
    NSString *place = path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] : nil;
    if (!place) return;
    [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    if (place.length > 1) [NSApp.windows.firstObject setFrame:NSRectFromString([place substringFromIndex:1]) display:NO];
    // While someone types in their editor, the window comes back without taking the keyboard.
    if ([place hasPrefix:@"-"]) {
        class_replaceMethod(NSApplication.class, @selector(activateIgnoringOtherApps:), imp_implementationWithBlock(^(id app, BOOL all) { (void)app; (void)all; }), "v@:c");
    }
    // The old window closes when this one has drawn.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [NSData.data writeToFile:[live() stringByAppendingPathComponent:@"ready"] atomically:YES];
    });
}
#endif

static uint64_t copy(NSData *from, uint8_t *out, size_t room) {
    if (from.length && from.length <= room) memcpy(out, from.bytes, from.length);
    return from.length;
}

/// Listens for tapped reminders. On iOS this has to happen before the app has finished starting, because one
/// that starts the app is only handed over to who listens by then.
void onevein_ready(void) {
    onevein_listen(^(NSString *page) { tell(@[@"visit", page]); });
}

/// Writes what the app should know before it draws. Returns the length, and writes nothing if `room` is
/// too small.
uint64_t onevein_first(uint8_t *out, size_t room) {
#if !TARGET_OS_IPHONE
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSDistributedNotificationCenter.defaultCenter addObserverForName:@"AppleInterfaceThemeChangedNotification" object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { (void)n; onevein_look_changed(); }];
    });
#endif
    onevein_ready();
    NSMutableData *all = [pack(look()) mutableCopy];
    [all appendData:kept()];
    watch();
    // The first call only asks for the length, so what the last version left stays until the second one.
    static NSData *before;
    NSString *path = live() ? [live() stringByAppendingPathComponent:@"state"] : nil;
    if (path && !before) {
        before = [NSData dataWithContentsOfFile:path];
        [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    }
    if (before) [all appendData:before];
    if (all.length <= room) before = nil;
    return copy(all, out, room);
}

/// Writes the messages for the app, and forgets them once they fit.
uint64_t onevein_next(uint8_t *out, size_t room) {
    uint64_t length = copy(waiting, out, room);
    if (length <= room) waiting = nil;
    return length;
}

/// Opens a link outside of the app.
static void launch(NSString *link) {
    NSURL *url = [NSURL URLWithString:link];
    if (!url) return;
#if TARGET_OS_IPHONE
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
#else
    [NSWorkspace.sharedWorkspace openURL:url];
#endif
}

#if TARGET_OS_IPHONE
/// The controller that is in front, for sheets.
static UIViewController *front(void) {
    UIViewController *top = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class]) top = ((UIWindowScene *)scene).keyWindow.rootViewController ?: top;
    }
    while (top.presentedViewController) top = top.presentedViewController;
    return top;
}
#endif

/// Offers the user the system's ways to send text or a link.
static void share(NSString *what) {
    BOOL link = [what hasPrefix:@"https://"] || [what hasPrefix:@"http://"];
    NSArray *items = @[(link ? [NSURL URLWithString:what] : nil) ?: what];
#if TARGET_OS_IPHONE
    UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:items applicationActivities:nil];
    UIViewController *under = front();
    // An iPad shows it as a bubble, which has to point at something.
    sheet.popoverPresentationController.sourceView = under.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(under.view.bounds), CGRectGetMidY(under.view.bounds), 1, 1);
    sheet.popoverPresentationController.permittedArrowDirections = 0;
    [under presentViewController:sheet animated:YES completion:nil];
#else
    NSView *view = NSApp.windows.firstObject.contentView;
    NSPoint at = [view convertPoint:view.window.mouseLocationOutsideOfEventStream fromView:nil];
    if (!NSPointInRect(at, view.bounds)) at = NSMakePoint(NSMidX(view.bounds), NSMidY(view.bounds));
    NSSharingServicePicker *menu = [[NSSharingServicePicker alloc] initWithItems:items];
    [menu showRelativeToRect:NSMakeRect(at.x, at.y, 1, 1) ofView:view preferredEdge:NSMinYEdge];
#endif
}

static void clip(NSString *text) {
#if TARGET_OS_IPHONE
    UIPasteboard.generalPasteboard.string = text;
#else
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:text forType:NSPasteboardTypeString];
#endif
}

/// `feel` is a name of `vein.Feel`.
static void buzz(NSString *feel) {
#if TARGET_OS_IPHONE
    if ([feel isEqualToString:@"Tap"]) {
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    } else {
        BOOL done = [feel isEqualToString:@"Done"];
        [[UINotificationFeedbackGenerator new] notificationOccurred:done ? UINotificationFeedbackTypeSuccess : UINotificationFeedbackTypeError];
    }
#else
    // Only a trackpad with a finger on it can do this.
    NSHapticFeedbackPattern pattern = [feel isEqualToString:@"Tap"] ? NSHapticFeedbackPatternAlignment : NSHapticFeedbackPatternLevelChange;
    [NSHapticFeedbackManager.defaultPerformer performFeedbackPattern:pattern performanceTime:NSHapticFeedbackPerformanceTimeNow];
#endif
}

/// Lets the user take or pick a photo. Its parts are the number of the question, and "camera" or "library".
static void photo(NSArray<NSData *> *parts) {
    NSString *n = text(parts, 1);
    id over = nil;
#if TARGET_OS_IPHONE
    over = front();
#endif
    onevein_photo(text(parts, 2), over, ^(NSString *name, NSString *why) { tell(@[@"picked", n, name ? @"200" : @"0", why, name ?: @""]); });
}

static void handle(NSArray<NSData *> *parts) {
    NSString *name = text(parts, 0);
    if ([name isEqualToString:@"look"]) {
#if TARGET_OS_IPHONE
        [NSNotificationCenter.defaultCenter postNotificationName:@"OneVeinLook" object:text(parts, 1)];
#endif
    } else if ([name isEqualToString:@"keep"]) {
        keep(text(parts, 1), text(parts, 2));
    } else if ([name isEqualToString:@"forget"]) {
        keep(text(parts, 1), nil);
    } else if ([name isEqualToString:@"ask"] && parts.count > 5) {
        ask(parts);
    } else if ([name isEqualToString:@"stop"]) {
        [asked[text(parts, 1)] cancel];
    } else if ([name isEqualToString:@"picture"]) {
        picture(parts);
    } else if ([name isEqualToString:@"unwanted"]) {
        [wanted[text(parts, 1)] cancel];
    } else if ([name isEqualToString:@"state"] && parts.count > 1) {
        leave(parts[1]);
    } else if ([name isEqualToString:@"launch"]) {
        launch(text(parts, 1));
    } else if ([name isEqualToString:@"share"]) {
        share(text(parts, 1));
    } else if ([name isEqualToString:@"copy"]) {
        clip(text(parts, 1));
    } else if ([name isEqualToString:@"buzz"]) {
        buzz(text(parts, 1));
    } else if ([name isEqualToString:@"remind"]) {
        NSString *n = text(parts, 1);
        onevein_remind(text(parts, 2), text(parts, 3), text(parts, 4), text(parts, 5), [text(parts, 6) isEqualToString:@"daily"], text(parts, 7).doubleValue, ^(BOOL yes) {
            tell(@[@"answer", n, yes ? @"200" : @"0", yes ? @"" : @"no notes", @""]);
        });
    } else if ([name isEqualToString:@"unremind"]) {
        onevein_unremind(text(parts, 1));
    } else if ([name isEqualToString:@"locate"]) {
        NSString *n = text(parts, 1);
        onevein_locate([text(parts, 2) isEqualToString:@"spot"], ^(NSString *place, NSString *why) {
            tell(@[@"answer", n, place ? @"200" : @"0", why, place ?: @""]);
        });
    } else if ([name isEqualToString:@"photo"]) {
        photo(parts);
    } else if ([name isEqualToString:@"discard"]) {
        NSURL *file = onevein_photo_file(text(parts, 1));
        if (file) [NSFileManager.defaultManager removeItemAtURL:file error:nil];
    } else if ([name isEqualToString:@"box"]) {
        onevein_box(parts, ^(NSArray *all) { tell(all); });
    } else if ([name isEqualToString:@"note"]) {
        NSLog(@"OneVein: %@", text(parts, 1));
    }
}

/// Does what the app asked for. `p` holds messages that follow each other.
void onevein_call(const uint8_t *p, size_t n) {
    size_t at = 0;
    uint32_t count, size;
    while (at < n && take(p, n, &at, &count)) {
        NSMutableArray<NSData *> *parts = [NSMutableArray array];
        for (uint32_t i = 0; i < count; i++) {
            if (!take(p, n, &at, &size) || size > n - at) return;
            [parts addObject:[NSData dataWithBytes:p + at length:size]];
            at += size;
        }
        handle(parts);
    }
}
