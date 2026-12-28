// Where the device is, on macOS and iOS.
#import "place.h"
#import <CoreLocation/CoreLocation.h>

/// One question about the place. It keeps itself alive until there is an answer.
@interface OneVeinPlace : NSObject <CLLocationManagerDelegate>
@property (nonatomic, copy) void (^done)(NSString *, NSString *);
@property (nonatomic, strong) CLLocationManager *manager;
@property (nonatomic, strong) OneVeinPlace *me;
@property (nonatomic) BOOL asked;
@end

@implementation OneVeinPlace

- (void)answer:(NSString *)place why:(NSString *)why {
    if (self.done) self.done(place, why);
    self.done = nil;
    self.manager.delegate = nil;
    self.me = nil;
}

/// The system calls this at the start, and again when the user has decided.
- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)manager {
    switch (manager.authorizationStatus) {
        case kCLAuthorizationStatusNotDetermined:
            [manager requestWhenInUseAuthorization];
            return;
        case kCLAuthorizationStatusDenied: case kCLAuthorizationStatusRestricted: {
            // The system also says "denied" if location is off for all apps. Asking takes time, so not here.
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                BOOL on = CLLocationManager.locationServicesEnabled;
                dispatch_async(dispatch_get_main_queue(), ^{ [self answer:nil why:on ? @"not allowed" : @"off"]; });
            });
            return;
        }
        default:
            if (!self.asked) [manager requestLocation];
            self.asked = YES;
    }
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)places {
    CLLocation *at = places.lastObject;
    [self answer:[NSString stringWithFormat:@"{\"lat\":%.7f,\"lon\":%.7f,\"within\":%.0f}", at.coordinate.latitude, at.coordinate.longitude, MAX(0, at.horizontalAccuracy)] why:@""];
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error {
    NSLog(@"OneVein: no location: %@", error.localizedDescription);
    [self answer:nil why:error.code == kCLErrorDenied ? @"not allowed" : @"no place"];
}

@end

void onevein_locate(BOOL exact, void (^done)(NSString *, NSString *)) {
    if (![NSBundle.mainBundle objectForInfoDictionaryKey:@"NSLocationWhenInUseUsageDescription"]) {
        NSLog(@"OneVein: Info.plist in platforms/ needs NSLocationWhenInUseUsageDescription, with what the app uses the location for");
        done(nil, @"no place");
        return;
    }
    OneVeinPlace *question = [OneVeinPlace new];
    question.me = question;
    question.done = done;
    question.manager = [CLLocationManager new];
    question.manager.desiredAccuracy = exact ? kCLLocationAccuracyBest : kCLLocationAccuracyKilometer;
    question.manager.delegate = question;
}
