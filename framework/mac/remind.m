// Notifications that the app plans itself, on macOS and iOS.
#import "remind.h"
#import <UserNotifications/UserNotifications.h>

@interface OneVeinNotes : NSObject <UNUserNotificationCenterDelegate>
@property (nonatomic, copy) void (^open)(NSString *);
@end

@implementation OneVeinNotes

- (void)userNotificationCenter:(UNUserNotificationCenter *)center willPresentNotification:(UNNotification *)note withCompletionHandler:(void (^)(UNNotificationPresentationOptions))done {
    done(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList | UNNotificationPresentationOptionSound);
}

- (void)userNotificationCenter:(UNUserNotificationCenter *)center didReceiveNotificationResponse:(UNNotificationResponse *)answer withCompletionHandler:(void (^)(void))done {
    NSString *page = answer.notification.request.content.userInfo[@"page"];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (page.length) self.open(page);
        done();
    });
}

@end

/// A program without a bundle, such as a speed test, has no notifications.
static UNUserNotificationCenter *center(void) {
    return NSBundle.mainBundle.bundleIdentifier ? UNUserNotificationCenter.currentNotificationCenter : nil;
}

void onevein_listen(void (^open)(NSString *)) {
    static OneVeinNotes *notes;
    if (notes || !center()) return;
    notes = [OneVeinNotes new];
    notes.open = open;
    center().delegate = notes;
}

void onevein_remind(NSString *key, NSString *title, NSString *words, NSString *page, BOOL daily, double when, void (^done)(BOOL)) {
    UNMutableNotificationContent *what = [UNMutableNotificationContent new];
    what.title = title;
    what.body = words;
    what.sound = UNNotificationSound.defaultSound;
    what.userInfo = @{ @"page": page };
    UNNotificationTrigger *trigger;
    if (daily) {
        NSDateComponents *time = [NSDateComponents new];
        time.hour = (NSInteger)when / 60;
        time.minute = (NSInteger)when % 60;
        trigger = [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:time repeats:YES];
    } else {
        trigger = [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:MAX(when / 1000, 0.1) repeats:NO];
    }
    UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:key content:what trigger:trigger];
    if (!center()) { done(NO); return; }
    [center() requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound completionHandler:^(BOOL yes, NSError *error) {
        if (error) NSLog(@"OneVein: no notifications: %@", error.localizedDescription);
        if (!yes) { done(NO); return; }
        [center() addNotificationRequest:request withCompletionHandler:^(NSError *problem) {
            if (problem) NSLog(@"OneVein: this reminder was not planned: %@", problem.localizedDescription);
            done(!problem);
        }];
    }];
}

void onevein_unremind(NSString *key) {
    [center() removePendingNotificationRequestsWithIdentifiers:@[key]];
    [center() removeDeliveredNotificationsWithIdentifiers:@[key]];
}
