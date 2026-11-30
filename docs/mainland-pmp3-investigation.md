# Mainland Vespa 180 Tech PMP3 investigation

Status: diagnostic/connection-lifecycle fixes only. Successful mainland first pairing is NOT established. No firmware changes, vehicle-control messages, auth bypass, map changes, or new proprietary commands.

## Evidence and limits

- Base: nxnson-pro/vesnavi, commit b9d4b3ad8eeeba4dfd8637efdaff3d099bd0201f, fetched 2026-11-30.
- User report: iPhone/iOS 27.2; official Vespa app pairs successfully; advertisement `NOPAIR:<suffix>`; service 1815, notify 2A5A, write 2A56. The suffix is deliberately omitted here. The precise meaning of NOPAIR is **unverified**; the name alone does not establish the module's pairing database state.
- Reported trace: TX eight-byte ID; RX `00 00 00 0E` with zero padding; TX `00 0E 69 50 68 6F 6E 65` (8 bytes); RX `00 01` with an all-zero payload. No 0F request. Repeated identity regeneration did not solve this.
- No original raw capture or APK was supplied. The user explicitly cannot provide an official-app capture. No official-success traffic comparison, APK decompilation, or hardware verification is claimed.
- The regression transcript uses synthetic padding lengths (12 request-padding bytes, eight auth-result zeros). These lengths are NOT protocol discoveries.

## Public sources consulted

1. Upstream code and `docs/pmp3-protocol.md`: https://github.com/nxnson-pro/vesnavi . PMP3 remains unverified on the author's actual scooter. Inherited handshake assumptions are not mainland validation.
2. HELLA manufacturer declaration: https://www.hella.com/forvia-com/assets/documents/PMP3_UKCA_DoC.pdf . Establishes a PMP3 MFECU product, not handshake bytes or compatibility with this individual module.
3. Vespa Snoop developer site: https://steelbytes.com/vespasnoop/ and official listing https://play.google.com/store/apps/details?id=com.steelbytes.vespasnoop . Lists PMP3/MIA and warns features depend on vehicle.
4. Snoop author's first-person protocol statement (2025-06-03): https://www.apriliaforum.com/forums/archive/index.php/t-372170.html . Describes PMP3 as HELLA; no wire specification.

Neither vendor page supplies a direct APK with an analysis permission/license established here. No unofficial APK mirror was used. JADX comparison remains conditional on obtaining an authorized APK and verifying its origin/analysis conditions; no inferred byte format is presented as a decompilation finding.

## Audit of the wire format (unchanged)

| Item | Existing implementation | Evidence / unknown |
|---|---|---|
| Device ID | `"0000" + hex(epoch milliseconds)`; odd-length hex inserts 0 before last digit, left-padded / last eight bytes | Inherited upstream rule. Unusual but identical on both platforms. Official ID construction, required prefix and uniqueness constraints **unverified**. Retained, persisted per device, never cloned from the official app. |
| Phone name | two-byte `00 0E` header + printable ASCII, diacritics removed, maximum 20 bytes; no NUL or padding | Reproduces the reported eight-byte `iPhone` reply. Official UTF-8/ASCII choice, terminator and fixed-length requirements **unverified**. No speculative wire change made. |
| 0E/0F/4F requests | prefix matching accepts zero-filled tails | Report supports padded 0E. Required total lengths and allowed padding **unverified**. |
| Challenge | existing guard: >=6 bytes, `00 00`, byte2 !=0, byte3 !=0F; proof uses four challenge bytes and saved eight-byte key | Inherited upstream matching and two-round arithmetic, not proven against mainland success. Other challenge patterns **unverified**, left unhandled. |
| `00 01` | all-zero payload is treated as rejection; nonzero is recorded but does not authenticate | User report supports rejection case; status structure, nonzero semantics and exact length **unverified**. |
| Acceptance / readiness | key exchange or saved-key proof, then `00 00 00 4F`, then `45 ... 01` | Inherited upstream acceptance meaning **unverified** on mainland device. A readiness notification/nonzero result alone can never authorize navigation. |
| Firmware exchange | existing 0003 / 4041 / 4434 / 4438 / 4439 responses retained | No new commands. Proprietary variant/firmware semantics **unverified**. Standard DIS values logged separately. |

## Confirmed software defects addressed

- Previously auth rejection only logged; it left the BLE link and queue alive. It now clears the session/queues/timers and closes the link, retaining evidence and saved pairing. Automatic retry is suspended until a manual Connect. An incomplete PMP3 disconnect also suspends auto-retry, avoiding a rejection/drop loop.
- Previously a challenge with no saved key silently used eight zero bytes. It now fails without transmitting a proof. Corrupt persisted ID/key lengths fail before any write.
- Previously any ready notification could enable the dashboard. Explicit session acceptance is now required; terminal failure ignores late notifications.
- Both transports serialize with-response writes, validate the negotiated write size, record UUID/length/phase, callback error/status and monotonic timing. Failed submissions/callbacks terminate PMP3. Write callback timeout: 10s; handshake/subscription deadline: 30s. These are application diagnostic policies, not observed protocol timings.
- Device Information service 180A: read-only 2A29 manufacturer, 2A24 model, 2A26 firmware, 2A27 hardware, 2A28 software. Only discovered readable characteristics are read, serially before subscribing to PMP3. Missing fields stay unknown; callbacks include raw value/length, decoded text and errors. A 3s discovery/read timeout closes the diagnostic attempt, without sending unknown commands.
- Logs retain GATT information after disconnection; the next connection starts a fresh table. Public bug-report export redacts stored IDs/keys, auth proofs and encoded phone names. Full local export still contains private handshake material and must not be committed.

## Tests and building

Paired Swift/Kotlin regression cases cover the reported padded 0E → name → rejection sequence for two IDs, keyless challenge refusal, real acceptance gating, stored-key reconnection, terminal rejection, restart, malformed lengths, ASCII name limits and unchanged ID vectors. Existing navigation/protocol regression tests remain in place. These prove code behavior only, not firmware interoperability or CoreBluetooth callback behavior.

Manual workflow: `.github/workflows/pmp3-diagnostic.yml` (`PMP3 diagnostic IPA`). It runs all Swift and Kotlin core tests before building the unsigned IPA on macOS, records source SHA/Xcode version/IPA SHA-256, uploads build logs and artifacts, and compiles the Android transport in a separate job. No release is published by this workflow; MARKETING_VERSION is unchanged. Sign the resulting IPA using your existing installation method.

The upstream CI may publish releases when a version tag is absent; its publishing steps are now limited to main. Push this diagnostic work on a feature branch.

Acceptance on the scooter still requires: legitimate fresh pairing, explicit acceptance, readiness, disconnect and saved-key reconnect. If it still fails immediately after the name, the added logs narrow the failure but cannot prove which unknown wire-format field the official app uses. Do not cycle speculative names, IDs, padding or unknown instructions automatically.

## Local verification on 2026-11-30

Kotlin JVM: 96 tests passed, zero failures/errors, including nine new PMP3 pairing regression cases and 13 existing PMP3 tests. Swift files and modified Android transport passed tree-sitter syntax parsing; both workflows parsed as YAML and `git diff --check` passed. Syntax parsing is NOT Swift compilation, Android SDK compilation, Xcode testing or hardware verification. Neither Swift nor either native transport has been compiled on this Windows host. The diagnostic workflow builds both native transports when the feature branch is pushed; upstream CI skips this branch to avoid duplicate builds.
