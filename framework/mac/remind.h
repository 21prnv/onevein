// Notifications that the app plans itself, on macOS and iOS.
#import <Foundation/Foundation.h>

/// Calls `open` on the main thread with the page of a notification the user tapped, and shows notifications
/// also while the app is in front. The system wants this before the app has started.
void onevein_listen(void (^open)(NSString *page));

/// Plans a notification, in place of an older one with the same `key`. `daily` says that `when` is a minute of
/// every day, and else it is in milliseconds from now. `done` hears on any thread whether the user allows it.
void onevein_remind(NSString *key, NSString *title, NSString *words, NSString *page, BOOL daily, double when, void (^done)(BOOL));

/// Takes back a notification, also if it shows already.
void onevein_unremind(NSString *key);
