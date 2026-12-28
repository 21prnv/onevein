// Photos the user takes or picks, on macOS and iOS. The app keeps each one as an upright JPEG in a folder of
// its own. Coding it again also drops where it was taken, which people do not expect to send along.
#import "photo.h"
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE
#import <AVFoundation/AVFoundation.h>
#import <PhotosUI/PhotosUI.h>
#import <UIKit/UIKit.h>
#else
#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#endif

/// The longest side a photo keeps, in pixels. The other platforms use the same.
static const int LARGEST = 4096;

/// What the names of photos start with, as in framework/vein/photo.blood.
static NSString *const PHOTO = @"photo:";

NSURL *onevein_photo_file(NSString *name) {
    NSString *file = [name hasPrefix:PHOTO] ? [name substringFromIndex:PHOTO.length] : @"";
    if (!file.length || [file hasPrefix:@"."] || [file containsString:@"/"]) return nil;
    NSURL *folder = [NSFileManager.defaultManager URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:nil];
    NSString *own = [NSString stringWithFormat:@"%@/photos", NSBundle.mainBundle.bundleIdentifier ?: @"onevein"];
    return [[folder URLByAppendingPathComponent:own] URLByAppendingPathComponent:file];
}

/// Puts `image` on white, because a JPEG can not be see-through.
static CGImageRef onWhite(CGImageRef image) CF_RETURNS_RETAINED {
    CGImageAlphaInfo alpha = CGImageGetAlphaInfo(image);
    if (alpha == kCGImageAlphaNone || alpha == kCGImageAlphaNoneSkipLast || alpha == kCGImageAlphaNoneSkipFirst) return CGImageRetain(image);
    CGRect all = CGRectMake(0, 0, CGImageGetWidth(image), CGImageGetHeight(image));
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef page = CGBitmapContextCreate(NULL, all.size.width, all.size.height, 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    if (!page) return CGImageRetain(image);
    CGContextSetRGBFillColor(page, 1, 1, 1, 1);
    CGContextFillRect(page, all);
    CGContextDrawImage(page, all, image);
    CGImageRef out = CGBitmapContextCreateImage(page);
    CGContextRelease(page);
    return out;
}

/// Keeps a picture, and returns its name, or nil if this device can not read it.
static NSString *store(NSData *picture) {
    CGImageSourceRef source = picture.length ? CGImageSourceCreateWithData((__bridge CFDataRef)picture, NULL) : NULL;
    if (!source) return nil;
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)@{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @(LARGEST),
    });
    CFRelease(source);
    if (!image) return nil;
    NSString *name = [NSString stringWithFormat:@"%@%@.jpg", PHOTO, NSUUID.UUID.UUIDString.lowercaseString];
    NSURL *file = onevein_photo_file(name);
    [NSFileManager.defaultManager createDirectoryAtURL:file.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    CGImageDestinationRef out = CGImageDestinationCreateWithURL((__bridge CFURLRef)file, CFSTR("public.jpeg"), 1, NULL);
    CGImageRef flat = onWhite(image);
    bool kept = false;
    if (out) {
        CGImageDestinationAddImage(out, flat, (__bridge CFDictionaryRef)@{ (id)kCGImageDestinationLossyCompressionQuality: @0.9 });
        kept = CGImageDestinationFinalize(out);
        CFRelease(out);
    }
    CGImageRelease(flat);
    CGImageRelease(image);
    return kept ? name : nil;
}

/// Keeps a picture away from the main thread, and answers.
static void finish(NSData *picture, void (^done)(NSString *, NSString *)) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *name = store(picture);
        done(name, name ? @"" : @"no photo");
    });
}

#if TARGET_OS_IPHONE

/// Listens to the sheet or camera that is open.
@interface OneVeinPhoto : NSObject <PHPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate, UIAdaptivePresentationControllerDelegate>
@property (nonatomic, copy) void (^done)(NSString *, NSString *);
@end

@implementation OneVeinPhoto

/// Who waits for the photo. There is one answer for each question.
- (void (^)(NSString *, NSString *))take {
    void (^done)(NSString *, NSString *) = self.done ?: ^(NSString *name, NSString *why) {};
    self.done = nil;
    return done;
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    void (^done)(NSString *, NSString *) = [self take];
    if (!results.count) { done(nil, @"cancelled"); return; }
    [results.firstObject.itemProvider loadDataRepresentationForTypeIdentifier:@"public.image" completionHandler:^(NSData *picture, NSError *error) {
        if (!picture) NSLog(@"OneVein: that photo did not load: %@", error.localizedDescription);
        finish(picture, done);
    }];
}

- (void)imagePickerController:(UIImagePickerController *)camera didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info {
    [camera dismissViewControllerAnimated:YES completion:nil];
    finish(UIImageJPEGRepresentation(info[UIImagePickerControllerOriginalImage], 1), [self take]);
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)camera {
    [camera dismissViewControllerAnimated:YES completion:nil];
    [self take](nil, @"cancelled");
}

/// The user pulled the sheet down.
- (void)presentationControllerDidDismiss:(UIPresentationController *)sheet { [self take](nil, @"cancelled"); }

@end

/// Opens the camera. The first time, the phone asks the user whether the app may use it.
static void shoot(UIViewController *over, OneVeinPhoto *listener) {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera]) { [listener take](nil, @"no camera"); return; }
    if (![NSBundle.mainBundle objectForInfoDictionaryKey:@"NSCameraUsageDescription"]) {
        NSLog(@"OneVein: platforms/ios/Info.plist needs NSCameraUsageDescription, with what the app uses the camera for");
        [listener take](nil, @"no camera");
        return;
    }
    AVAuthorizationStatus may = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
    if (may == AVAuthorizationStatusNotDetermined) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL yes) {
            dispatch_async(dispatch_get_main_queue(), ^{ shoot(over, listener); });
        }];
        return;
    }
    if (may != AVAuthorizationStatusAuthorized) { [listener take](nil, @"denied"); return; }
    UIImagePickerController *camera = [UIImagePickerController new];
    camera.sourceType = UIImagePickerControllerSourceTypeCamera;
    camera.delegate = listener;
    [over presentViewController:camera animated:YES completion:nil];
}

void onevein_photo(NSString *from, id over, void (^done)(NSString *, NSString *)) {
    static OneVeinPhoto *listener;
    if (!listener) listener = [OneVeinPhoto new];
    // A second tap while the sheet is on its way: the photo goes to the one who asked last.
    BOOL open = listener.done != nil;
    if (open) [listener take](nil, @"cancelled");
    listener.done = done;
    if (open) return;
    if ([from isEqualToString:@"camera"]) { shoot(over, listener); return; }
    PHPickerConfiguration *what = [PHPickerConfiguration new];
    what.filter = PHPickerFilter.imagesFilter;
    PHPickerViewController *sheet = [[PHPickerViewController alloc] initWithConfiguration:what];
    sheet.delegate = listener;
    sheet.presentationController.delegate = listener;
    [over presentViewController:sheet animated:YES completion:nil];
}

#else

void onevein_photo(NSString *from, id over, void (^done)(NSString *, NSString *)) {
    NSWindow *window = NSApp.windows.firstObject;
    if (window.attachedSheet) { done(nil, @"cancelled"); return; }
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowedContentTypes = @[UTTypeImage];
    [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse answer) {
        if (answer != NSModalResponseOK) { done(nil, @"cancelled"); return; }
        finish([NSData dataWithContentsOfURL:panel.URL], done);
    }];
}

#endif
