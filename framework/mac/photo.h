// Photos the user takes or picks, on macOS and iOS. Everything here runs on the main thread.
#import <Foundation/Foundation.h>

/// Lets the user take a photo with the "camera", or pick one from the "library". `over` is the controller in
/// front, which only iOS needs. `done` gets the photo's name, or nil and why there is none, on any thread.
void onevein_photo(NSString *from, id over, void (^done)(NSString *name, NSString *why));

/// Where a photo with this name is, or nil if it can not be the name of one.
NSURL *onevein_photo_file(NSString *name);
