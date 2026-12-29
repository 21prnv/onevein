// The system's own text box over a field with several lines, on macOS and iOS. See framework/host/box.blood.
// Everything here runs on the main thread.
#import <Foundation/Foundation.h>
#include <TargetConditionals.h>

/// Lays the text box over a field and gives it the keyboard. `parts` is the message "box", and without a field
/// in it the box goes away. `tell` sends messages to the app.
void onevein_box(NSArray<NSData *> *parts, void (^tell)(NSArray *parts));

#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>

/// The view with the app.
@protocol OneVeinHome
/// Whether a finger is down. The keyboard waits for it, because it changes the size of the app.
- (BOOL)held;
@end

/// The box goes into this view.
extern __weak UIView<OneVeinHome> *onevein_home;

/// The finger let go. The first opens the keyboard if it waited for that, and the second closes it.
void onevein_box_take(void);
void onevein_box_leave(void);

/// Whether the text box has the keyboard.
BOOL onevein_box_types(void);
#endif
