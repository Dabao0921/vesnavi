#import <UIKit/UIKit.h>
#import <CoreLocation/CoreLocation.h>

NS_ASSUME_NONNULL_BEGIN
/// All coordinates from POI search belong to Amap/GCJ02. All callbacks run on the main queue.
@interface VNAMapPlace : NSObject
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) NSString *address;
@property(nonatomic) double latitude;
@property(nonatomic) double longitude;
@end

@interface VNAMapBridge : NSObject
@property(nonatomic, readonly) UIView *mapView;
@property(nonatomic) BOOL voiceEnabled;
@property(nonatomic, copy, nullable) void (^onGuidance)(NSInteger icon, NSString *currentRoad, NSString *nextRoad, NSInteger distance, NSInteger remaining, NSInteger seconds, BOOL arrived);
@property(nonatomic, copy, nullable) void (^onLog)(NSString *message);
@property(nonatomic, copy, nullable) void (^onArrival)(void);
/// Call only after the rider has explicitly accepted the displayed Amap privacy notice.
- (nullable instancetype)initWithAPIKey:(NSString *)key NS_SWIFT_NAME(init(apiKey:));
- (void)search:(NSString *)query nearGPS:(CLLocationCoordinate2D)gps completion:(void (^)(NSArray<VNAMapPlace *> *_Nullable places, NSError *_Nullable error))completion;
- (void)planTo:(VNAMapPlace *)place fromGPS:(CLLocation *)gps completion:(void (^)(NSInteger distance, NSInteger seconds, NSError *_Nullable error))completion NS_SWIFT_NAME(plan(to:fromGPS:completion:));
- (BOOL)startNavigation;
- (void)stop;
- (void)recenter;
@end
NS_ASSUME_NONNULL_END
