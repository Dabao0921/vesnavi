# Native Amap iOS navigation

The app defaults to an independent Amap map/search/navigation stack. Apple Maps remains selectable in Settings. Bluetooth transport, authentication, PMP2/PMP3 codecs and Android are unchanged. Live SDK instructions enter the existing NavigationState → DashboardThrottle → DashboardSink path; no scooter opcodes are added.

NavigationState now exposes its existing memberwise construction contract to external provider adapters. Field defaults and wire behavior are retained; Kotlin's data class already exposes this constructor.

## Evidence and dependencies

Pinned IDFA-free vendor SDKs: AMapNavi 11.3.300 (includes the map SDK), AMapSearch 9.8.1, AMapFoundation 1.9.5. `scripts/fetch-amap-sdk.py` downloads official archives and verifies SHA-256. Vendor binaries are ignored by Git.

- [Official project setup](https://lbs.amap.com/api/navigation-sdk-for-ios/guide/create-project/cocoapods)
- [Privacy initialization](https://lbs.amap.com/api/ios-navi-sdk/guide/create-project/ios-navi-privacy)
- [GPS navigation](https://lbs.amap.com/api/ios-navi-sdk/guide/navigation-map/gps-navi)
- [Live guidance data](https://lbs.amap.com/api/ios-navi-sdk/guide/navigation-map/navi-info)
- [Internal speech synthesis](https://lbs.amap.com/api/ios-navi-sdk/guide/voice/speech-synthesizer)

The downloaded public SDK headers define the APIs and enum values used by VNAMapBridge and AMapGuidance. No proprietary app was decompiled.

CoreLocation planning fixes are WGS84; only the official SDK GPS-to-Amap converter is applied, once. Search POIs, route calculation, native route drawing and live GPS navigation then remain within Amap. Apple route geometry and mainland display correction are not used in this path. The SDK handles location matching and automatic off-route recalculation; the app does not construct simplified straight segments.

Preview uses independent route calculation and starts GPS navigation with that returned route group. Cancellation generations and timeouts reject stale search/route callbacks. Unsupported maneuver icons are logged and skipped, not guessed. The SDK's internal TTS provides optional voice guidance. There is no Amap speed-limit feed yet.

**Route profile:** driving, avoiding highways and tolls (vendor strategy 7). This is not the separately activated motorcycle routing service and does not validate all motorcycle restrictions.

## Configuration and privacy

No SDK instance is created before the rider accepts the in-app vendor privacy notice. The notice links the vendor policy and explains location/device/network processing. The original location and Bluetooth permissions are retained.

Unsigned product Bundle ID stays `com.nxnson.vespanav`. An iOS SDK Key must match the final identifier produced by the rider's signing tool. A local ignored `App/AMapPrivate.plist` contains `APIKey` and `ExpectedBundleIdentifier`; the app checks the latter before SDK initialization. Public Actions always writes an empty configuration. A private distribution can replace only this unsigned IPA resource locally after verifying CI identity. Never commit a Key, signed user identifier, account data or logs. Public builds allow entering one's own Key on the consent screen. The SDK remains responsible for server authorization.

Run `python3 scripts/fetch-amap-sdk.py`, create the local plist, then `xcodegen generate` and build on a Mac. Native mapping regressions run with the existing AppleMapGeometryTests macOS scheme, without needing the iOS SDK or a live Key. Full CI compiles the SDK bridge and runs both core regression suites. Device road/locked-screen behavior still requires real-world validation.

## 安装与连接顺序

1. 使用原来的 AltStore/SideStore 和原账号覆盖安装，保留 App 数据及现有车辆密钥，不卸载、不重新生成设备 ID。
2. 首次进入选择“Agree and enable Amap”，阅读并同意高德隐私说明；开启定位及精确位置。如果提示 Bundle ID 不匹配，先核对签名后的标识，不能通过绕过校验解决。
3. 车辆通电，在 App 顶部点击车辆图标，沿用此前已经成功的连接方式，等到已连接。此次没有改变车辆配对或认证流程。
4. 点击“Search Amap destinations”，输入目的地并选择搜索结果。等待高德路线预览，先检查路线是否贴合道路。
5. 点击“Start navigation”。手机转向提示来自高德，仪表使用已有发送通道显示箭头和距离。
6. 如果仪表未更新，导出 App 现有日志，并说明手机是否已经显示高德实时转向提示；不要重置配对密钥。静止检查路线即可，实际道路与锁屏效果另行验证。
