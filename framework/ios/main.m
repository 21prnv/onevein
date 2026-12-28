// Opens one full-screen view that runs the app.
#import "OneVeinController.h"

// In device.m: listens for tapped reminders.
extern void onevein_ready(void);

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    onevein_ready();
    NSURL *files = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController =
        [[OneVeinController alloc] initWithSnapshotURL:[files URLByAppendingPathComponent:@"state"]];
    self.window.rootViewController.view.backgroundColor = [UIColor colorWithRed:0.067 green:0.067 blue:0.075 alpha:1];
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); }
}
