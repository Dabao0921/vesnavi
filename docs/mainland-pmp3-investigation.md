# Mainland Vespa 180 Tech PMP3 investigation

Current implementation: [upstream iOS baseline v4](pmp3-ios-baseline.md). The sections below and the v3 document preserve historical investigations; Android-derived timing, firmware gating and heartbeat changes have been withdrawn at the user's instruction. The original iOS app's observed vehicle navigation-page transition is partial interoperability evidence. Successful mainland first pairing and arrows are NOT established. No firmware changes, vehicle-control messages, auth bypass or map changes.

## Evidence and limits

- Base: nxnson-pro/vesnavi, commit b9d4b3ad8eeeba4dfd8637efdaff3d099bd0201f, fetched 2026-11-30.
- User report: iPhone/iOS 27.2; official Vespa app pairs successfully; advertisement `NOPAIR:<suffix>`; service 1815, notify 2A5A, write 2A56. The suffix is deliberately omitted here. The precise meaning of NOPAIR is **unverified**; the name alone does not establish the module's pairing database state.
- Reported trace: TX eight-byte ID; RX `00 00 00 0E` with zero padding; TX `00 0E 69 50 68 6F 6E 65` (8 bytes); RX `00 01` with an all-zero payload. No 0F request. Repeated identity regeneration did not solve this.
- No original raw capture or APK was supplied. The user explicitly cannot provide an official-app capture. No official-success traffic comparison, APK decompilation, or hardware verification is claimed.
- The first diagnostic used synthetic status padding. A private 2026-11-30 log now establishes 16-byte 0E requests (12 trailing zeros) and 19-byte 0001 statuses (17 trailing zeros) in all nine attempts. Test IDs remain synthetic; no raw private log is committed.

## Public sources consulted

1. Upstream code and `docs/pmp3-protocol.md`: https://github.com/nxnson-pro/vesnavi . PMP3 remains unverified on the author's actual scooter. Inherited handshake assumptions are not mainland validation.
2. HELLA manufacturer declaration: https://www.hella.com/forvia-com/assets/documents/PMP3_UKCA_DoC.pdf . Establishes a PMP3 MFECU product, not handshake bytes or compatibility with this individual module.
3. Vespa Snoop developer site: https://steelbytes.com/vespasnoop/ and official listing https://play.google.com/store/apps/details?id=com.steelbytes.vespasnoop . Lists PMP3/MIA and warns features depend on vehicle.
4. Snoop author's first-person protocol statement (2025-06-03): https://www.apriliaforum.com/forums/archive/index.php/t-372170.html . Describes PMP3 as HELLA; no wire specification.

At the initial audit neither vendor page supplied a direct APK; no APK comparison had been performed. The subsequent local candidate-package comparison, its third-party provenance, and its limits are documented below. This does not establish an official iOS success capture.

## Audit of the wire format (unchanged)

| Item | Existing implementation | Evidence / unknown |
|---|---|---|
| Device ID | `"0000" + hex(epoch milliseconds)`; odd-length hex inserts 0 before last digit, left-padded / last eight bytes | Inherited upstream rule. Unusual but identical on both platforms. Official ID construction, required prefix and uniqueness constraints **unverified**. Retained, persisted per device, never cloned from the official app. |
| Phone name | two-byte `00 0E` header + printable ASCII, diacritics removed, maximum 20 bytes; no NUL or padding | Reproduces the reported eight-byte `iPhone` reply. Official UTF-8/ASCII choice, terminator and fixed-length requirements **unverified**. No speculative wire change made. |
| 0E/0F/4F requests | prefix matching accepts zero-filled tails | Report supports padded 0E. Required total lengths and allowed padding **unverified**. |
| Challenge | existing guard: >=6 bytes, `00 00`, byte2 !=0, byte3 !=0F; proof uses four challenge bytes and saved eight-byte key | Inherited upstream matching and two-round arithmetic, not proven against mainland success. Other challenge patterns **unverified**, left unhandled. |
| `00 01` | all-zero/nonzero payloads are both recorded as UNVERIFIED status; neither authenticates | 19-byte all-zero status is observed. Its meaning (rejection, acknowledgement or other status) is **unverified**; do not infer success or failure solely from it. |
| Acceptance / readiness | key exchange or saved-key proof, then `00 00 00 4F`, then `45 ... 01` | Inherited upstream acceptance meaning **unverified** on mainland device. A readiness notification/nonzero result alone can never authorize navigation. |
| Firmware exchange | existing 0003 / 4041 / 4434 / 4438 / 4439 responses retained | No new commands. Proprietary variant/firmware semantics **unverified**. Standard DIS values logged separately. |

## Confirmed software defects addressed

- Transport failure/timeout clears the session/queues/timers and closes the link, retaining evidence and saved pairing. Automatic retry is suspended until a manual Connect. A well-formed 0001 status is not by itself classified as failure. An incomplete PMP3 disconnect also suspends auto-retry, avoiding a rejection/drop loop.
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

## Follow-up from the 2026-11-30 device test (status observation v2)

Confirmed by a private user-supplied device log: HELLA India Automotive Pvt. Ltd., PMP3, hardware 02.00, firmware 02.60. Nine connection attempts across two exported sessions used two client IDs; each completed both with-response writes without GATT error. The wire sequence was always ID (8 bytes), padded 0E request (16 bytes), iPhone name reply (8 bytes), all-zero 0001 status (19 bytes). No 0F was recorded. The user confirmed every retry was manual.

Important correction: the first diagnostic interpreted the all-zero status as a rejection and initiated disconnect roughly 1–22ms afterwards. The trace therefore cannot show whether the module would send another request if allowed to continue. It proves neither a phone-name format bug nor an official pairing refusal. There is still no successful reference traffic to settle this.

V2 records all well-formed 0001 statuses as UNVERIFIED and keeps the original 30s handshake deadline (status packets do not extend it). It sends no reply to that status and never grants authentication or readiness from it. Only an actual 0F request can initiate the inherited new-key flow; acceptance and ready notifications remain required. Timeout, GATT errors and missing-key challenges still terminate and suspend retries. This is passive observation, not a compatibility-success claim. Phone-name encoding, ID generation, padding and wire commands are unchanged.

Matching Swift/Kotlin tests now replay the observed 16/8/19 byte lengths, assert zero extra writes/authorization on status, allow a hypothetical delayed 0F followed by normal authentication, and assert timeout ends observation and ignores late packets. The delayed-0F test is synthetic coverage, not an observed device behavior. Kotlin local verification: 97 tests passed.

## Subsequent Android candidate-package comparison (2026-11-30)

The user requested reference-app analysis instead of speculative device retries. A locally obtained Android Vespa candidate package (public package ID `it.piaggio.vespasport`, version 2.12.6 / 10251619) and a Snoop 2.3.3 candidate were examined with standalone JADX CLI 1.5.6. The Vespa package ID/publisher were cross-checked against the official Google Play listing. Packages came from third-party distribution, not from the user's installed apps or directly from Google Play; signer metadata matching download-page declarations is not full cryptographic origin verification. These candidates are not the user's iOS app and no successful official-app traffic was captured. No APK was executed or modified.

Vespa base APK SHA-256: `73f119187ba94683af4d9f0cc7ce07c20ea39b963ea4766d2afe87d104c0086c`. Snoop APK SHA-256: `a711fa0b16e68f5f8e6347a79a5e35f8e10b1888df18af5dc2d10e90c86fcb57`. Third-party binaries, decompiled code and internal identifiers are deliberately excluded from this repository. The main candidate's relevant classes decompiled successfully; critical length/status/delay decisions were also checked in fallback instruction output. Snoop's whole-package decompilation reported 108 errors, so it supplies limited corroboration only.

Own interoperability findings:

- The main candidate's upper PMP3 connection layer calls the examined BLE implementation; it is more than a package-string match, although runtime path selection on the user's iOS app remains unknown.
- Its client ID uses the same persisted timestamp-hex construction, including inserting a zero before the final digit when necessary. At present-day timestamps this agrees with the existing eight-byte VesNavi ID. No evidence supports changing that wire field.
- Its 0E request is a 16-byte zero-padded message. Its name reply is `00 0E` followed by up to 20 encoded name bytes, without an extra NUL or fixed-length padding. The candidate uses default string-to-byte encoding; this does not establish an ASCII-only specification. For the observed ASCII `iPhone`, the reply matches VesNavi's eight bytes. Non-ASCII behavior remains a separate unverified compatibility issue.
- Both candidates treat `00 01` with an all-zero payload as authentication failure. This supersedes v2's claim that no reference interpretation is available. It supports rejection semantics, but does not identify why this device rejects the attempt or prove that its firmware matches the Android candidate in every state.
- A real 0F request precedes first-pairing material. The private trace ends before that exchange, so it cannot validate the proof algorithm or key generation on this firmware.
- The main candidate has distinct success paths: 4F for new pairing, and a nonzero 0001 result for saved-key authentication. Requiring 4F after every saved-key proof can therefore block a valid reconnect. Any future support for that path must require a valid stored key and a proof actually sent in the current attempt; an unsolicited nonzero packet must never grant authorization. This does not explain the observed all-zero first-pair failure.
- The main candidate schedules its ID write after 300ms and its name reply after 100ms. VesNavi's observed writes are immediate. This is a concrete timing difference, not proof of a firmware-required minimum or a guaranteed fix. The candidates differ in scheduling strategy; do not label a copied delay as a verified cause.

Correction of the v2 recommendation: immediate disconnection censored subsequent notifications, but two reference implementations now support the failure interpretation. Waiting for a hypothetical delayed 0F is no longer the primary proposed remedy. V2 remains passive diagnostic coverage and is not recommended as an established compatibility update. No speculative phone-name, padding, ID, or timing change was made during this comparison. First-pairing registration state, OS-level association and timing remain hypotheses until supported by matching evidence.

## iOS 2.14.2 (156) and the next ignition cycle

The supplied IPA identifies itself as `it.piaggio.vespasport`. Its Info.plist
declares both CoreBluetooth background roles. The arm64 executable carries
LC_ENCRYPTION_INFO_64 (cryptid 1) and visible HELLA vehicle event names.
The packaged pairing tutorial tells riders to enter pairing mode at key-on,
select the PMP3 entry with a headset icon in iOS Settings, and finish in the app.
These are static observations. They do not establish packet contents, how the
official app stores credentials, or what happened during an app switch.

The successful VesNavi recording contains a new-pairing request and acceptance.
The later failed recording contains neither. A system Bluetooth bond alone
cannot restore an absent application credential. Devices remain keyed by their
CoreBluetooth identifier. No name-based key migration is supported.

CoreBluetooth can restore peripherals already connected or connecting
([Apple background processing guide](https://developer.apple.com/library/archive/documentation/NetworkingInternetWeb/Conceptual/CoreBluetooth_concepts/CoreBluetoothBackgroundProcessingForIOSApps/PerformingTasksWhileYourAppIsInTheBackground.html)).
Resume discovery on an already-connected remembered peripheral after power-on,
reuse an active notification subscription, and perform fresh authentication.
Read optional Device Information after acceptance. A late dashboard status must
not expire a completed authentication. Ignition-cycle testing on this specific
scooter remains outstanding.
