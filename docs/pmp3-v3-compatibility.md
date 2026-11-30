# PMP3 compatibility v3

Historical build 10. Superseded by [the upstream iOS baseline v4](pmp3-ios-baseline.md)
after the user's request to remove Android-derived timing, firmware gating and
heartbeat assumptions. This document is not the current implementation contract.

Full VesNavi app, existing map/navigation services and PMP2 code retained. Mainland
180 Tech successful authentication and displayed arrows are **not yet verified**.
This document describes implemented safeguards and reference evidence, not a
claim that installing an IPA guarantees interoperability.

## Failure reproduced

The latest private export reports Ready with no pairing key, then only repeated
`55 01 05 C6` writes. It lacks handshake and write callbacks and has no build
identity. Its format differs from the previous instrumented build. It cannot
establish successful authentication or identify which build was installed.

The earlier private trace shows a 16-byte 0E request, an eight-byte iPhone name
reply, and a 19-byte all-zero 0001 result. Replay tests use those frame lengths
with synthetic IDs. The later export's missing handshake is not invented: the
ignition-only test is explicitly a synthetic reproduction of the old Ready bug.
No personal logs or identifiers are committed.

## Independent states and authorization

- BLE connection is transport availability.
- The 45 packet's byte 4 reports ignition/power in the Android reference. It
  cannot authenticate a client or confirm that navigation is displayed.
- A valid eight-byte key must be exchanged after an actual 0F request, or used
  to answer a real challenge. The transport must submit that exact exchange to
  GATT; generating or queueing a packet is insufficient.
- Only then may a real 4F acceptance or nonzero 0001 result mark authentication.
  Both success forms exist in the reference; no unobserved exclusivity between
  first pairing and reconnect is imposed. Unsolicited success fails closed.
- Navigation TX additionally requires a positive 45 power report and the ordered
  variant -> firmware -> hardware response exchange (4434 -> 4438 -> 4439).
  The main Android candidate enters device-ready on the hardware response; the
  secondary candidate also gates navigation on its initialized version fields.
  A candidate key stored on disk does not count as session authentication.
- All-zero 0001 results fail and release the connection. Terminal sessions
  ignore later Ready/acceptance packets. Automatic retries remain suspended
  until manual Connect. Power-off, failure, disconnect, forgetting pairing and
  stopping navigation clear/revoke the corresponding navigation state and queue.
- The debug page's Navigation TX state means a known C6 write was acknowledged
  at GATT, not that an arrow was acknowledged by the TFT.

The initial write is scheduled after 300ms; generated handshake responses after
100ms, matching the Android candidate. The queue still waits for GATT callbacks.
Delays are cancelled on teardown and bound to the current session. These values
are compatibility evidence, **not a proven cause of the mainland failure or
firmware-required minimums**. No identity/name/padding changes or new keys without
a real pairing request were introduced.

The reference's heartbeat is a periodic 3s task after device initialization,
conditionally sending 4842 only while ignition is off. Both transports now apply
that condition instead of sending a one-off heartbeat after an ignition-on packet.
Navigation refresh remains once per second while authenticated and ready. No task
starts before authentication and initialization; teardown cancels it.

## Reference provenance and navigation review

See [the investigation ledger](mainland-pmp3-investigation.md) for package versions,
hashes, third-party provenance and decompiler limitations. Standalone JADX 1.5.6
was used because the REA Android provider dependency is unavailable. Relevant
status/length/delay branches were checked against fallback instructions. Later
whole-package decompilation reports 164 errors in the main candidate and 108 in
the secondary candidate; it is not a complete verified reconstruction. No binaries
were executed and no third-party code/resources/internal names are committed.

Own findings from the navigation call path:

- The secondary Android candidate prefixes C6 with `55 01 05`, matching existing
  VesNavi packets. The main candidate has a PMP3 navigation path, not just PMP2.
- The basic C6 maneuver and time/distance fields match the existing tag layout.
  Text/UI encoding and optional fields vary by configured vehicle model. The
  China 180 Tech model-to-variant mapping is **unverified**.
- The main candidate contains navigation start/stop tags `06 04 00` and
  `06 03 00`, but emits them conditionally by UI/model path. Their necessity on
  this mainland TFT is **unverified**. They were not blindly appended to all
  PMP3 packets. Existing PMP2 navigation activation behavior is retained.
- No per-C6 display acknowledgement is established. Successful GATT write
  callbacks are necessary transport diagnostics, not proof of rendering.
- Current PMP3 text remains the existing ASCII transliteration. Chinese street
  name rendering and a firmware-specific text mode are **unverified**. Maps and
  routing services were not changed.
- PMP3 mileage/engine telemetry is not implemented. The existing telemetry
  decoder is for PMP2/Cobo; the UI now states this instead of waiting forever.
  No speculative ECU subscriptions or vehicle-control commands were added.

## Diagnostics and focused verification

My scooter -> PMP3 / 180 Tech (also linked from Bluetooth Lab) displays BLE,
authentication, power report, navigation permission, navigation TX, key presence,
phase, failure, standard 180A information and write callbacks. Arrow controls
are disabled without legal authentication/readiness. Raw PMP3 commands are
disabled. Complete exports include app version/build and retained handshake
evidence even after rolling navigation logs are trimmed; Clear log clears both.

Swift/Kotlin regression vectors cover the recorded rejection, false Ready with
no key, candidate-key-only sessions, submitted vs queued exchanges, both success
forms, saved-key reconnect, wrong/missing proofs, malformed packets, nonzero
control padding, power-off, revocation, restart and incomplete/out-of-order
initialization. Existing PMP2 tests remain
in the same core suite. Local Kotlin: 104 tests passed; native compilation and
Swift tests require the GitHub workflow. Syntax parsing alone is not compilation.

The existing feature-branch workflow builds the complete unsigned application
as `VesNavi-180Tech.ipa` after Swift/Kotlin tests and also compiles Android. It
does not publish a release or change map services. The IPA must be signed with
the user's normal installation method. Hardware acceptance still requires real
first pairing, saved-key reconnect and visible navigation arrows.
