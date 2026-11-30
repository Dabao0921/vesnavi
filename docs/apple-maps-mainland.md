# iOS Apple Maps routing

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
