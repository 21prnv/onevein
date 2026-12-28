// What the app gets from macOS and iOS, and what it asks of them. Both platforms compile this file.
//
// A message is a name with some parts: how many parts, then the length and the bytes of each, as in
// framework/vein/wire.blood. Everything here runs on the main thread, except `tell`.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include <TargetConditionals.h>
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

/// Sends a request. Its parts are its number, method, address and body, then names and values of headers.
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
    if (parts[4].length && ![method isEqualToString:@"GET"]) request.HTTPBody = parts[4];
    for (NSUInteger i = 5; i + 1 < parts.count; i += 2) [request setValue:text(parts, i + 1) forHTTPHeaderField:text(parts, i)];
    NSURLSessionTask *task = [session() dataTaskWithRequest:request completionHandler:^(NSData *body, NSURLResponse *answer, NSError *error) {
        [asked removeObjectForKey:n];
        if (error.code == NSURLErrorCancelled) return;
        if (error) NSLog(@"OneVein: no answer from %@: %@", url.host, error.localizedDescription);
        NSInteger status = error ? 0 : ((NSHTTPURLResponse *)answer).statusCode;
        tell(@[@"answer", n, @(status).stringValue, error ? why(error) : @"", error || !body ? NSData.data : body]);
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
        NSData *file = [from containsString:@".."] ? nil : [NSData dataWithContentsOfFile:path];
        if (!file) NSLog(@"OneVein: there is no %@ in the app's assets folder", from);
        show(file);
    });
}

void onevein_look_changed(void) { tell(look()); }

static uint64_t copy(NSData *from, uint8_t *out, size_t room) {
    if (from.length && from.length <= room) memcpy(out, from.bytes, from.length);
    return from.length;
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
    NSMutableData *all = [pack(look()) mutableCopy];
    [all appendData:kept()];
    return copy(all, out, room);
}

/// Writes the messages for the app, and forgets them once they fit.
uint64_t onevein_next(uint8_t *out, size_t room) {
    uint64_t length = copy(waiting, out, room);
    if (length <= room) waiting = nil;
    return length;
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
    } else if ([name isEqualToString:@"ask"] && parts.count > 4) {
        ask(parts);
    } else if ([name isEqualToString:@"stop"]) {
        [asked[text(parts, 1)] cancel];
    } else if ([name isEqualToString:@"picture"]) {
        picture(parts);
    } else if ([name isEqualToString:@"unwanted"]) {
        [wanted[text(parts, 1)] cancel];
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
