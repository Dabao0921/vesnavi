#import "VNAMapBridge.h"
#import <AMapNaviKit/AMapNaviKit.h>
#import <AMapNaviKit/MAMapKit.h>
#import <AMapFoundationKit/AMapUtility.h>
#import <AMapSearchKit/AMapSearchKit.h>
#import <AMapFoundationKit/AMapFoundationKit.h>

@implementation VNAMapPlace
@end

static NSError *VNError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"VesNavi.AMap" code:code userInfo:@{NSLocalizedDescriptionKey:message}];
}
static NSError *VNProviderError(NSError *error) {
    // SDK error payloads can contain request URLs/keys. Export codes only.
    return VNError(error.code, [NSString stringWithFormat:@"高德服务错误 %ld。请检查 Key、已安装的 Bundle ID、网络及服务权限。", (long)error.code]);
}
static void VNMain(dispatch_block_t block) {
    if ([NSThread isMainThread]) block(); else dispatch_async(dispatch_get_main_queue(), block);
}

@interface VNAMapBridge () <AMapNaviDriveManagerDelegate, AMapNaviDriveDataRepresentable, AMapSearchDelegate>
@property(nonatomic, strong) AMapNaviDriveManager *manager;
@property(nonatomic, strong) AMapNaviDriveView *driveView;
@property(nonatomic, strong) AMapSearchAPI *searchAPI;
@property(nonatomic, strong, nullable) AMapPOIKeywordsSearchRequest *searchRequest;
@property(nonatomic, copy, nullable) void (^searchCompletion)(NSArray<VNAMapPlace *> *_Nullable, NSError *_Nullable);
@property(nonatomic, copy, nullable) void (^planCompletion)(NSInteger, NSInteger, NSError *_Nullable);
@property(nonatomic, strong, nullable) AMapNaviRouteGroup *routeGroup;
@property(nonatomic) NSUInteger planGeneration;
@property(nonatomic) BOOL navigating;
@end

@implementation VNAMapBridge
- (instancetype)initWithAPIKey:(NSString *)key {
    if (!(self = [super init])) return nil;
    // These declarations follow a real consent action in AMapNavigationService.
    [[AMapNaviManagerConfig sharedConfig] updatePrivacyShow:AMapPrivacyShowStatusDidShow privacyInfo:AMapPrivacyInfoStatusDidContain];
    [[AMapNaviManagerConfig sharedConfig] updatePrivacyAgree:AMapPrivacyAgreeStatusDidAgree];
    [AMapSearchAPI updatePrivacyShow:AMapPrivacyShowStatusDidShow privacyInfo:AMapPrivacyInfoStatusDidContain];
    [AMapSearchAPI updatePrivacyAgree:AMapPrivacyAgreeStatusDidAgree];
    [MAMapView updatePrivacyShow:AMapPrivacyShowStatusDidShow privacyInfo:AMapPrivacyInfoStatusDidContain];
    [MAMapView updatePrivacyAgree:AMapPrivacyAgreeStatusDidAgree];
    [AMapServices sharedServices].apiKey = key;
    [AMapServices sharedServices].enableHTTPS = YES;
    _manager = [AMapNaviDriveManager sharedInstance];
    if (!_manager) return nil;
    _manager.delegate = self;
    _manager.allowsBackgroundLocationUpdates = NO;
    _manager.pausesLocationUpdatesAutomatically = NO;
    _manager.isUseInternalTTS = YES;
    [_manager addDataRepresentative:self];
    _driveView = [[AMapNaviDriveView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    _driveView.showUIElements = NO;
    _driveView.logoEnable = YES;
    _driveView.showCompass = YES;
    _driveView.mapShowTraffic = YES;
    _driveView.showMode = AMapNaviDriveViewShowModeNormal;
    [_manager addDataRepresentative:_driveView];
    _searchAPI = [[AMapSearchAPI alloc] init];
    _searchAPI.delegate = self;
    _voiceEnabled = YES;
    return self;
}
- (UIView *)mapView { return self.driveView; }
- (void)setVoiceEnabled:(BOOL)voiceEnabled { _voiceEnabled = voiceEnabled; self.manager.isUseInternalTTS = voiceEnabled; }

- (void)search:(NSString *)query nearGPS:(CLLocationCoordinate2D)gps completion:(void (^)(NSArray<VNAMapPlace *> *, NSError *))completion {
    if (self.searchCompletion) self.searchCompletion(nil, VNError(NSUserCancelledError, @"搜索已取消"));
    self.searchCompletion = completion;
    AMapPOIKeywordsSearchRequest *request = [AMapPOIKeywordsSearchRequest new];
    request.keywords = query;
    request.offset = 20;
    request.cityLimit = NO;
    if (CLLocationCoordinate2DIsValid(gps)) {
        CLLocationCoordinate2D point = AMapCoordinateConvert(gps, AMapCoordinateTypeGPS);
        request.location = [AMapGeoPoint locationWithLatitude:point.latitude longitude:point.longitude];
    }
    self.searchRequest = request;
    [self.searchAPI AMapPOIKeywordsSearch:request];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        typeof(self) self = weakSelf;
        if (!self || self.searchRequest != request) return;
        void (^done)(NSArray *, NSError *) = self.searchCompletion;
        self.searchRequest = nil; self.searchCompletion = nil;
        if (done) done(nil, VNError(NSURLErrorTimedOut, @"高德搜索超时，请重试"));
    });
}
- (void)onPOISearchDone:(AMapPOISearchBaseRequest *)request response:(AMapPOISearchResponse *)response {
    VNMain(^{
        if (self.searchRequest != request) return;
        NSMutableArray *places = [NSMutableArray array];
        for (AMapPOI *poi in response.pois) {
            if (!poi.location || !CLLocationCoordinate2DIsValid(CLLocationCoordinate2DMake(poi.location.latitude, poi.location.longitude))) continue;
            VNAMapPlace *p = [VNAMapPlace new];
            p.identifier = poi.uid ?: @""; p.name = poi.name ?: @"";
            p.address = poi.address ?: @""; p.latitude = poi.location.latitude; p.longitude = poi.location.longitude;
            [places addObject:p];
        }
        void (^done)(NSArray *, NSError *) = self.searchCompletion;
        self.searchRequest = nil; self.searchCompletion = nil;
        if (done) done(places, nil);
    });
}
- (void)AMapSearchRequest:(id)request didFailWithError:(NSError *)error {
    VNMain(^{
        if (self.searchRequest != request) return;
        void (^done)(NSArray *, NSError *) = self.searchCompletion;
        self.searchRequest = nil; self.searchCompletion = nil;
        if (done) done(nil, VNProviderError(error));
    });
}

- (void)planTo:(VNAMapPlace *)place fromGPS:(CLLocation *)gps completion:(void (^)(NSInteger, NSInteger, NSError *))completion {
    [self stop];
    NSUInteger generation = ++self.planGeneration;
    self.planCompletion = completion;
    CLLocationCoordinate2D start = AMapCoordinateConvert(gps.coordinate, AMapCoordinateTypeGPS);
    AMapNaviPOIInfo *from = [AMapNaviPOIInfo new];
    from.locPoint = [AMapNaviPoint locationWithLatitude:start.latitude longitude:start.longitude];
    from.startAngle = gps.course;
    AMapNaviPOIInfo *to = [AMapNaviPOIInfo new];
    to.mid = place.identifier; to.name = place.name;
    to.locPoint = [AMapNaviPoint locationWithLatitude:place.latitude longitude:place.longitude];
    __weak typeof(self) weakSelf = self;
    BOOL accepted = [self.manager independentCalculateDriveRouteWithStartPOIInfo:from endPOIInfo:to wayPOIInfos:nil drivingStrategy:AMapNaviDrivingStrategySingleAvoidHighwayAndCost callback:^(AMapNaviRouteGroup *group, NSError *error) {
        VNMain(^{
            typeof(self) self = weakSelf;
            if (!self || generation != self.planGeneration || !self.planCompletion) return;
            void (^done)(NSInteger, NSInteger, NSError *) = self.planCompletion; self.planCompletion = nil;
            if (!group.naviRoute || error) { done(0, 0, error ? VNProviderError(error) : VNError(-1, @"高德没有返回可用路线")); return; }
            self.routeGroup = group;
            self.driveView.showRoute = YES;
            [self.driveView driveManager:self.manager updateNaviRoute:group.naviRoute];
            self.driveView.showMode = AMapNaviDriveViewShowModeOverview;
            [self.driveView updateRoutePolylineInTheVisualRangeWhenTheShowModeIsOverview];
            if (self.onLog) self.onLog(@"AMap route calculated; SDK map/search/route coordinates=GCJ02; start converted by official SDK; no Apple geometry");
            done(group.naviRoute.routeLength, group.naviRoute.routeTime, nil);
        });
    }];
    if (!accepted && self.planCompletion) { self.planCompletion = nil; completion(0,0,VNError(-2,@"高德拒绝算路参数")); }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        typeof(self) self = weakSelf;
        if (!self || generation != self.planGeneration || !self.planCompletion) return;
        void (^done)(NSInteger, NSInteger, NSError *) = self.planCompletion;
        self.planCompletion = nil; ++self.planGeneration;
        done(0,0,VNError(NSURLErrorTimedOut,@"高德算路超时，请重试"));
    });
}
- (BOOL)startNavigation {
    if (!self.routeGroup) return NO;
    self.manager.allowsBackgroundLocationUpdates = YES;
    self.navigating = YES;
    BOOL started = [self.manager startGPSNavi:self.routeGroup];
    self.navigating = started;
    if (!started) self.manager.allowsBackgroundLocationUpdates = NO;
    if (started) self.driveView.showMode = AMapNaviDriveViewShowModeCarPositionLocked;
    return started;
}
- (void)stop {
    self.navigating = NO; ++self.planGeneration;
    if (self.searchCompletion) {
        void (^done)(NSArray *, NSError *) = self.searchCompletion;
        self.searchCompletion = nil; self.searchRequest = nil;
        done(nil, VNError(NSUserCancelledError, @"搜索已取消"));
    }
    if (self.planCompletion) { void (^done)(NSInteger,NSInteger,NSError *) = self.planCompletion; self.planCompletion = nil; done(0,0,VNError(NSUserCancelledError,@"路线已取消")); }
    [self.manager stopNavi]; self.routeGroup = nil;
    self.manager.allowsBackgroundLocationUpdates = NO;
    self.driveView.showMode = AMapNaviDriveViewShowModeNormal;
    self.driveView.showRoute = NO;
}
- (void)recenter { self.driveView.showMode = AMapNaviDriveViewShowModeCarPositionLocked; }
- (void)driveManager:(AMapNaviDriveManager *)manager updateNaviInfo:(AMapNaviInfo *)info {
    if (!info) return;
    NSInteger icon = info.iconType, distance = info.segmentRemainDistance, remaining = info.routeRemainDistance, seconds = info.routeRemainTime;
    NSString *current = [info.currentRoadName copy] ?: @"", *next = [info.nextRoadName copy] ?: @"";
    VNMain(^{ if (self.navigating && self.onGuidance) self.onGuidance(icon,current,next,distance,remaining,seconds,icon == AMapNaviIconTypeArrivedDestination); });
}
- (void)driveManagerOnArrivedDestination:(AMapNaviDriveManager *)manager {
    VNMain(^{ if (self.navigating && self.onArrival) self.onArrival(); });
}
- (void)driveManagerNeedRecalculateRouteForYaw:(AMapNaviDriveManager *)manager {
    VNMain(^{ if (self.onLog) self.onLog(@"AMap SDK requested off-route recalculation"); });
}
- (void)driveManager:(AMapNaviDriveManager *)manager onCalculateRouteFailure:(NSError *)error {
    VNMain(^{ if (self.navigating && self.onLog) self.onLog([NSString stringWithFormat:@"AMap reroute error code=%ld; existing guidance retained",(long)error.code]); });
}
- (void)dealloc {
    [_manager stopNavi]; [_manager removeDataRepresentative:_driveView]; [_manager removeDataRepresentative:self];
    if (_manager.delegate == self) _manager.delegate = nil;
    _searchAPI.delegate = nil; _manager = nil;
    [AMapNaviDriveManager destroyInstance];
}
@end
