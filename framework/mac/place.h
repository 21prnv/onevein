// Where the device is, on macOS and iOS. Everything here runs on the main thread.
#import <Foundation/Foundation.h>

/// Finds out where the device is, once. The first time, the system asks the user. `exact` takes longer.
/// `done` gets the place as `vein.Place` reads it, or nil and why there is none.
void onevein_locate(BOOL exact, void (^done)(NSString *place, NSString *why));
