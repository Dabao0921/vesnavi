# iOS Apple Maps routing

## Follow-up: explicit mainland display projection (supersedes native-only fix)

The owner installed build 15 and confirmed that its route still misses the roads,
while the location dot and the built-in Maps app are correct. The private export
reports a near-zero route-start/GPS gap and zero difference between the two SDK
coordinate accessors. Thus changing the accessor did not numerically change the
coordinates on this device, and the native-only fix is **not vehicle-verified as
successful**. It must not be described as having resolved the offset.

A local, approximate comparison of the screenshot's start-to-dot displacement
with the published WGS84-to-GCJ02 offset supports the forward display correction's
direction and scale. The estimate uses manually selected pixels, a rounded screen
route length and a coarse public city reference, not a dump of the rider's GPS.
It is supporting evidence, not a proof of Apple's undocumented regional behavior.
No screenshots, rider coordinates or raw logs are included in the repository.

The calculation domain is left exactly as before. Only display objects are
projected forward for destinations whose country code is CN. MapKit placemark
country information is used first; coordinate-only saved places use the standard
reverse-geocoder with an exact-destination cache. Country is not inferred from a
phone's language, nor from the broad conversion algorithm's bounding box.
Other countries, unknown country and the disabled preference use the original
native overlay. This is a mainland-route correction; it is not a universal datum
detector or a claim that every Apple SDK returns the same coordinate system.

The setting **Mainland China map alignment** defaults on, applies only to CN
destinations, and can be disabled if a map provider/SDK already aligns the route.
All custom map objects shown alongside the active route share this display
projection. The native UserAnnotation, CoreLocation data, navigation engine,
pairing, authentication and wire-packet implementations are unchanged. Display
projection always starts from immutable calculation coordinates, so repeated
redraws/settings changes cannot accumulate an extra shift.

Five more native tests cover a separately generated public conversion vector,
country gating/opt-out/invalid coordinates, immutable calculation data, preventing
double conversion, and unchanged guidance against original GPS positions. These
tests establish numeric and separation contracts, **not on-device road alignment**.
New logs identify the country, chosen display projection and display-shift length;
the shift is a drawing adjustment, not a reported GPS error.

Projection provenance:

- [Amap coordinate reference](https://lbs.amap.com/api/javascript-api-v2/guide/transform/convertfrom):
  distinguishes GPS/WGS84 and Amap/GCJ02.
- [eviltransform reference](https://github.com/googollee/eviltransform/tree/03ba58d92dfda57f8a1635f3805483c8fc10bd77):
  forward approximation adapted under BSD-2-Clause. Full attribution/license is
  included in App/ThirdPartyNotices.txt and shipped inside the application bundle.

Independent Amap SDK fallback is **not enabled**: it needs the owner's iOS SDK
Key bound to the installed Bundle ID. No third-party key is borrowed or embedded.
The official motorcycle route feature additionally needs separate commercial
activation; a generic car route must not be advertised as motorcycle routing.
See [Amap key setup](https://lbs.amap.com/api/ios-location-sdk/guide/create-project/get-key)
and [motorcycle feature requirements](https://lbs.amap.com/api/ios-navi-sdk/guide/route-plan/motorcycle-route-plan).

## Follow-up: native route geometry

After installing build 13 the owner confirmed that the displayed location dot is
correct, but the green route does not align with the basemap's roads. This narrows
the report to route geometry/rendering rather than proving a CoreLocation error.

Build 13 extracted `MKPolyline.points()[i].coordinate` into NavCore coordinates,
then reconstructed a SwiftUI `MapPolyline(coordinates:)`. That unnecessary
projection/coordinate/overlay round trip did not preserve the native MKRoute as
the display source. Public documentation does not establish which mainland datum
or metadata explains this particular device's offset, so a specific GCJ02/WGS84
conversion direction remains **unverified**. No guessed correction is applied.

This revision retains the original MKRoute and renders it using `MapPolyline(route)`.
The calculation path reads full-route and step coordinates with
`MKMultiPoint.getCoordinates(_:range:)`. A single immutable result keeps the
display route and calculation route together through planning, starting, rerouting
and cancellation. GPS settings, Bluetooth transport, authentication and packet
builders remain unchanged from build 13.

The log records `display=native MKRoute`, the coordinate accessor, and the maximum
sampled difference between SDK-decoded coordinates and raw projected points. That
difference is diagnostic only: zero is possible, it does not identify a datum and
is never used to move a point. Coordinates themselves are not logged.

Five native MapKit tests run on macOS without an app host, network, permissions or
vehicle. They cover original-overlay identity/order, SDK accessor use, navigation
against decoded points, invalid geometry and zero/one-point step shapes. A
synthetic MKPolyline subclass deliberately returns coordinate values different
from its raw projected points; this protects the accessor boundary, **not** a
claim of reproducing Apple's China backend or a measured GCJ02 transform.
Mainland on-device visual alignment remains a required real-world check.

Relevant public APIs:

- [MapPolyline native route initializer](https://developer.apple.com/documentation/mapkit/mappolyline)
- [MKMultiPoint coordinate accessor](https://developer.apple.com/documentation/mapkit/mkmultipoint/getcoordinates(_:range:))
- [Apple overlay example](https://developer.apple.com/library/archive/documentation/UserExperience/Conceptual/LocationAwarenessPG/ProvidingDirections/ProvidingDirections.html)

The remainder describes the initial Apple Maps change in build 13.

## Evidence and scope

The owner confirmed successful pairing and dashboard navigation with build 11
(`376d76c5ffe89855b9092129ef776c04ef23a551`). The supplied private capture includes
a genuine new-pair request, key submission and acceptance. Neither that capture,
the key, nor the owner's locations are committed. Previous investigation notes
describe the evidence available at their original revision, not this later result.

The remaining report is a tens-to-hundreds-of-meters position/route offset in
VesNavi, while other maps on the same phone position correctly. The Bluetooth
capture has no GPS accuracy, age or coordinates; it cannot establish the exact
cause of that offset. A WGS84/GCJ02 mismatch is a hypothesis, not a measured fact.

Two source-level facts motivate this change:

- Browsing requested 100 m accuracy and a 50 m distance filter, then route planning
  used the cached position without checking its age/accuracy.
- iOS search/display used MapKit while directions used OSRM or GraphHopper.

The new iOS route path uses the platform's public MKDirections API throughout.
No guessed coordinate shift is applied. Existing external providers remain in
NavCore for their existing consumers, but are not used as an iOS route fallback.

## Changes

- Foreground browsing requests best accuracy and updates after 5 m; background
  browsing still stops GPS. Navigating keeps its existing background GPS mode.
- Planning and starting require a valid fix no more than 5 s old, with reported
  accuracy at most 50 m. A separate existing precise-fix session waits up to 12 s
  for 20 m accuracy if the latest fix is insufficient. These are acceptance limits,
  not a claim that the measured position has no error.
- MapKit supplies source/destination, route geometry and step instructions.
  Localized instructions are retained. Public written turn wording and geometric
  angles are mapped to the existing arrow enum; MapKit has no public typed
  maneuver property. Unsupported wording uses geometry, not a private API.
- Driving directions request avoidance of highways and tolls. This is **not
  motorcycle routing** and cannot guarantee local motorcycle restrictions.
- Old asynchronous planning/rerouting results cannot overwrite a cancelled route
  or a newer destination. Moving away from the preview origin refreshes the route
  before navigation starts.
- An off-route sample holds the last projected progress instead of jumping to
  the beginning of that segment; an off-route sample cannot declare arrival.
- Aggregate GPS accuracy/age/acceptance and route provider/start/end gaps are
  logged, without logging the rider's coordinates or destination text.

## Compatibility and validation boundary

`App/VespaBLE.swift`, `NavCore/PMP3Session.swift`, `NavCore/PMP3.swift`, and the
PMP2/Cobo wire implementation are unchanged from the vehicle-verified build 11.
Pairing identities and keys retain their existing storage keys. Core model/logic
additions are mirrored into Kotlin for repository consistency, not as protocol
evidence. Existing provider/parser and Bluetooth regression suites remain.

New regression cases cover stale/coarse/invalid fixes, Chinese/English/Vietnamese
turn wording, road-name false positives, preserved native instructions, off-route
progress, false arrival and instruction indexing at revisited junctions. CI compiles the complete iOS application. Native map
rendering, mainland route availability, arrow timing and real GPS accuracy still
require a road test; compilation/unit tests are not substitutes for that.

## Sources

- [Apple MKDirections](https://developer.apple.com/documentation/mapkit/mkdirections):
  public driving/walking route API and request cancellation.
- [Apple route steps](https://developer.apple.com/documentation/mapkit/mkroute/step):
  public step polyline and written instructions.
- [Apple highway preference](https://developer.apple.com/documentation/mapkit/mkdirections/request/highwaypreference):
  available from iOS 16; avoidance is a request preference.
- [Apple current location](https://developer.apple.com/documentation/corelocation/getting-the-current-location-of-a-device):
  requested accuracy is configured by the app.

See [Chinese connection and navigation instructions](180-tech-connection-zh.md).
