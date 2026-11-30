# PMP3 v4: upstream iOS baseline

This revision follows the user's instruction to use the upstream **iOS source**
and actual vehicle behavior, not Android candidate packages, as the implementation
baseline. It supersedes the v3 timing, firmware prerequisite and heartbeat policy.

Upstream was fetched again on 2026-11-30: commit
`b9d4b3ad8eeeba4dfd8637efdaff3d099bd0201f` (0.1.5).

## Evidence

- [iOS session](https://github.com/nxnson-pro/vesnavi/blob/b9d4b3ad8eeeba4dfd8637efdaff3d099bd0201f/NavCore/Sources/NavCore/PMP3Session.swift): prefix matching, name/key exchange, status 45, firmware responses, heartbeat bytes.
- [iOS transport](https://github.com/nxnson-pro/vesnavi/blob/b9d4b3ad8eeeba4dfd8637efdaff3d099bd0201f/App/VespaBLE.swift): immediate queue submission, write-with-response, one heartbeat about 3s after Ready, then 1Hz navigation refresh.
- [iOS packet builder](https://github.com/nxnson-pro/vesnavi/blob/b9d4b3ad8eeeba4dfd8637efdaff3d099bd0201f/NavCore/Sources/NavCore/PMP3.swift): C6 header, maneuver/distance/text fields and existing text modes.
- Vehicle evidence: the user confirms pressing the original app's arrow buttons
  automatically switched the **vehicle display** into its navigation page. Arrows
  did not render. This is an observed response, not merely an app Ready label.
  The precise triggering packet and its correlation to authentication remain
  unverified; the supplied later export contains only 60 TX lines and no RX.
- A missing local key does not prove that the module ignored the phone's data.
  The user's observed screen transition contradicts that overbroad interpretation.
  No successful cryptographic exchange is established by the available export.

## Changes back to the iOS path

1. Removed the fixed 300ms identity / 100ms response delays introduced from the
   Android comparison. Retained the upstream serial GATT write queue and callbacks.
2. Removed ordered firmware exchange as a navigation prerequisite. The original
   iOS implementation does not require it. Firmware/version replies remain
   diagnostic and no longer revoke readiness. The UI calls this firmware
   information, not initialization or authentication.
3. Restored one 4842 heartbeat about 3s after authorized readiness and a 1Hz C6
   refresh, as in upstream iOS. Removed the Android ignition-off periodic policy.
4. Restored upstream prefix matching for 0E/0F/4F. Unknown trailing fields are
   retained in logs, not assumed to be mandatory zero padding.
5. A well-formed 0001 status before the app has submitted any key exchange/proof
   is recorded without forcing an immediate disconnect. It cannot grant
   authentication. The original 30s diagnostic deadline still bounds observation.
   Rejection after an actual submitted exchange still terminates the attempt.
6. Kept upstream C6 contents, header, icon codes, distances, text encoding and
   options unchanged. No new navigation activation instruction, speculative text
   mode, or PMP2-only field is sent to PMP3.

The Kotlin port mirrors this iOS logic solely to satisfy the repository's shared
core consistency rule. It is **not protocol evidence** and was not consulted to
choose these behaviors.

## Safety boundary and unresolved result

The original iOS code could expose Ready and send C6 without a locally stored
key. That behavior is not silently restored as proof of legal authentication:
the user's standing requirement forbids sending navigation before confirmed
authentication, using zero-key proofs, bypassing authentication or faking success.
Actual exchange submission, a valid stored/generated key and vehicle acceptance
are still required for the app's authenticated state and navigation permission.

Consequently the screen-triggering **packet format and timing** are preserved;
this does not claim reproduction of the original app's unauthenticated sending
behavior. The user's actual response is respected as partial interoperability
evidence. Why the arrows are absent, what authentication basis the mainland
module expects, the meaning of pre-exchange 0001 on this firmware, and the
necessary vehicle-specific navigation activation fields remain **unverified**.

No maps, PMP2/Cobo wire behavior, vehicle firmware or vehicle-control features
were changed. GATT diagnostics, standard 180A information, bounded failure
cleanup and handshake retention remain. Tests cover the two unchanged upstream
left/right packet vectors, pre-exchange observation without authorization,
actual later pairing, legal saved-key proof, optional firmware information,
extended-prefix frames and failure/revocation.

The new continuation after a pre-exchange status is a **synthetic test**, not a
captured successful mainland pairing. CI success is not real-vehicle acceptance.
