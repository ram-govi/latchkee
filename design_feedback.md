# Design Draft Review: MacPass

* **Reviewed Document:** `design_draft.md` (cross-referenced with `concepts_brief.md`)
* **Date:** 2026-11-18
* **Status:** Feedback / Action Items

---

## Executive Summary

`design_draft.md` establishes a clear, focused scope for a native macOS KDBX4 client with strong modular boundaries (`MacPassCore`, `MacPassModel`, `MacPassSecurity`, `MacPassSearch`, `MacPassApp`). However, there are **critical cryptographic specification mismatches** regarding Apple `CryptoKit` and the KDBX4 block format, several **macOS sandbox and Keychain implementation gaps**, and a few **missing user journeys** that should be resolved before implementation begins.

---

## 1. Critical Technical Issues (Cryptography & KDBX4 Spec)

### 1.1 `CryptoKit` Does Not Support `AES-256-CBC` or Raw `ChaCha20`
* **Reference:** `design_draft.md` lines 118, 160
* **Issue:** The draft specifies using Apple `CryptoKit` for `AES-256-CBC` and `ChaCha20` decryption. `CryptoKit` only exposes AEAD ciphers (`AES.GCM` and `ChaChaPoly`), which require authentication tags and cannot decrypt KDBX4's raw `AES-256-CBC` (PKCS#7 padded) or raw `ChaCha20` (RFC 7539, unauthenticated by Poly1305) payloads.
* **Recommendation:**
  * Use **CommonCrypto** (`CCCrypt` with `kCCAlgorithmAES` and `kCCOptionPKCS7Padding`) for `AES-256-CBC`.
  * Use a pure Swift or vendored C implementation for raw `ChaCha20` and `Salsa20` (required for both outer ChaCha20 payloads and inner protected stream decryption).

### 1.2 Missing KDBX4 HMAC-SHA256 Block Stream Verification
* **Reference:** `design_draft.md` lines 152–162 (Cryptographic Pipeline)
* **Issue:** The pipeline diagram shows `Verify Header HMAC-SHA256` followed directly by payload decryption. In KDBX4, the encrypted payload itself is framed into **HMAC-SHA256-authenticated blocks** (each block contains a 32-byte HMAC, a 4-byte block length, and ciphertext) that must be verified sequentially before decompression.
* **Recommendation:** Update the pipeline diagram and `MacPassCore` specification to explicitly include HMAC-SHA256 block-stream verification prior to gzip decompression.

### 1.3 Pure Swift Argon2 vs. Sub-Second Unlock Goal
* **Reference:** `design_draft.md` lines 11, 39, 149
* **Issue:** Open Question 1 commits to a pure Swift Argon2 implementation to avoid external dynamic libraries. However, pure Swift Argon2 without heavy SIMD and unsafe-pointer optimization can be 5–20x slower than optimized C (`libargon2`), threatening the "sub-second database access" goal on databases with standard memory/iteration parameters.
* **Recommendation:** Re-evaluate vendoring the reference C `libargon2` as a static C target inside Swift Package Manager (SPM). This remains 100% self-contained in SPM with no external dynamic libraries while delivering native performance.

### 1.4 Inner Stream Cipher & Keyfile Inconsistencies
* **Reference:** `design_draft.md` lines 119, 144, 166
* **Issue:**
  * Line 119 lists `Salsa20 or ChaCha20` for inner stream decryption, while the pipeline diagram (line 166) only mentions `Salsa20`. KDBX4 defaults to `ChaCha20` (InnerRandomStreamID `3`), though `Salsa20` (`2`) can appear.
  * Line 144 lists `[Master Password / Keyfile]`, but keyfile parsing (XML v1.0/v2.0, 32-byte binary, and composite key SHA-256 construction) is not covered in Goals, CUJs, or `MacPassCore`.
* **Recommendation:** Align line 166 to `ChaCha20 / Salsa20` and explicitly document keyfile/composite key support (or mark keyfiles as a non-goal/later phase).

### 1.5 XML Parser Naming & XXE Protection
* **Reference:** `design_draft.md` line 166
* **Issue:** The draft references `libxml2 / XMLDecoder`. `XMLDecoder` is not a built-in Apple Foundation class (Foundation provides `XMLParser` and `XMLDocument`). Additionally, `concepts_brief.md` highlights XXE prevention, which was omitted here.
* **Recommendation:** Specify `Foundation.XMLParser` (with `shouldResolveExternalEntities = false`) or `libxml2` with entity expansion disabled.

---

## 2. macOS Security & Platform Gaps

### 2.1 Keychain KEK Storage & Biometry Invalidation
* **Reference:** `design_draft.md` lines 26, 129
* **Issue:** `KeychainManager` stores a Key Encryption Key (KEK) with `kSecAccessControlBiometryAny` to unwrap the master key, but the draft does not specify where the *wrapped* master key blob is stored. Additionally, `kSecAccessControlBiometryAny` allows Touch ID unlock to continue working even if a new fingerprint is enrolled on the Mac.
* **Recommendation:**
  * Clarify whether the master/composite key is stored directly as a Keychain generic password protected by the biometric ACL, or wrapped by a Secure Enclave key (`SecKey`).
  * Consider `kSecAccessControlBiometryCurrentSet` instead of `BiometryAny` so adding a new Touch ID fingerprint invalidates quick-unlock until the master password is re-entered.

### 2.2 App Sandbox Constraints (Bookmarks & Global Hotkeys)
* **Reference:** `design_draft.md` lines 47, 139, 179
* **Issue:** The draft does not address macOS App Sandbox implications:
  * Accessing user-selected `.kdbx` files across launches in a sandboxed app requires **Security-Scoped Bookmarks** (`startAccessingSecurityScopedResource()`).
  * Global hotkeys implemented via `NSEvent.addGlobalMonitorForEvents` or `CGEventTap` require Accessibility permissions, whereas Carbon's `RegisterEventHotKey` works inside the sandbox without Accessibility prompts.
* **Recommendation:** Document sandboxing status and specify Security-Scoped Bookmarks and `RegisterEventHotKey` (if sandboxed).

### 2.3 Clipboard Auto-Clear Mechanism
* **Reference:** `design_draft.md` line 130
* **Issue:** Checking "if the hash matches" before clearing `NSPasteboard.general` requires reading back the clipboard contents after 30 seconds, which can read sensitive data copied by the user from other apps and trigger macOS pasteboard access notifications.
* **Recommendation:** Capture `NSPasteboard.general.changeCount` at copy time and only clear the pasteboard if `changeCount` is unchanged after 30 seconds. Also clear the pasteboard on app lock or termination.

### 2.4 `mlock()` Limits & SwiftUI `String` Materialization
* **Reference:** `design_draft.md` lines 120, 172–173
* **Issue:** `mlock()` can fail if `RLIMIT_MEMLOCK` is exceeded. Additionally, SwiftUI `Text` and `SecureField` views require standard immutable `String` values, which create unmanaged heap copies.
* **Recommendation:** Ensure `SecureBytes` handles `mlock()` failures gracefully without crashing, and keep secrets in `SecureBytes` until the exact moment of user-triggered Copy or Reveal.

---

## 3. File Synchronization & Atomic Persistence

### 3.1 Coordinate Writes with `NSFileCoordinator`
* **Reference:** `design_draft.md` lines 179–184
* **Issue:** `NSFileCoordinator` is specified for reading, but atomic replacement (`replaceItemAt`) is not explicitly wrapped in a write coordinator.
* **Recommendation:** Execute `replaceItemAt` inside `NSFileCoordinator.coordinate(writingItemAt:options:.forReplacing:)` to prevent cloud sync daemons from reading or syncing mid-swap.

### 3.2 Sibling `.kdbx.bak` Sync Behavior
* **Reference:** `design_draft.md` line 184
* **Issue:** Passing `backupItemName: ".filename.kdbx.bak"` to `replaceItemAt` creates the backup in the same directory as the database. If the database lives in iCloud Drive or Dropbox, the backup file will also be synced to the cloud.
* **Recommendation:** Confirm whether syncing `.kdbx.bak` is intentional, or store rolling backups locally in `~/Library/Application Support/MacPass/`.

---

## 4. Product, UX & Scope Alignment

### 4.1 Resolve Open Question 2 via Phased Roadmap
* **Reference:** `design_draft.md` lines 28, 40, 180–184
* **Issue:** Open Question 2 asks whether write support should be staged after read-only stability, yet Goal 5 and the File Synchronization section already commit to full write support.
* **Recommendation:** Adopt the 3-phase roadmap from `concepts_brief.md` directly in `design_draft.md`:
  * **Phase 1 (Read-Only MVP):** KDBX4 parsing, Argon2, in-memory search, SwiftUI list/inspector.
  * **Phase 2 (Platform Integration):** Touch ID Keychain unlock, auto-lock, concealed pasteboard with auto-clear.
  * **Phase 3 (Mutations):** Entry editing, password generation, atomic write + `.kdbx.bak` backup.

### 4.2 Missing Critical User Journeys (CUJs)
* **Reference:** `design_draft.md` lines 42–61
* **Issue:** The current CUJs assume Touch ID is already enrolled and only cover copying a password on `Enter`.
* **Recommendation:** Add CUJs for:
  1. **Cold Start / Master Password Unlock:** Opening a `.kdbx` file for the first time, entering a master password (and optional keyfile), handling invalid password errors, and enrolling Touch ID.
  2. **Username Copy & Entry Inspection:** Keyboard shortcuts for copying username vs. password and revealing fields in the inspector.
  3. **Auto-Lock & Biometric Fallback:** Inactivity/sleep lock behavior and falling back to master password entry when Touch ID fails or is cancelled.

---
---

# Round 2 Review: Revised `design_draft.md`

* **Date:** 2026-11-18
* **Status:** Feedback / Action Items

## Executive Summary

The revised draft resolves most Round 1 items (CommonCrypto for AES-CBC, block-stream HMAC, vendored `libargon2`, `BiometryCurrentSet`, `changeCount` clearing, sandbox bookmarks, phased roadmap, new CUJs). Remaining gaps fall into four groups: **KDBX4 spec correctness**, **data-loss risk on save (Phase 3)**, **keyboard UX conflicts**, and **packaging/entitlements**. Items 1.1, 1.2 and 2.1 are blocking: without them the app either cannot open real databases or silently destroys data on save.

---

## 1. KDBX4 Spec Correctness

### 1.1 Missing KDBX4 Inner Header (Blocking)
* **Reference:** lines 197–207 (pipeline), 352–354 (`KDBX4XMLParser`)
* **Issue:** In KDBX4, the decompressed payload begins with a binary **inner header** (TLV: inner random stream ID, inner random stream key, binary attachments) before the XML. The inner stream key needed to decrypt protected values comes from here, not the outer header. The draft omits it entirely.
* **Recommendation:** Add an `InnerHeaderParser` step between decompression and XML parsing; route attachment binaries to the model.

### 1.2 `Compression` Framework Does Not Handle Gzip (Blocking)
* **Reference:** lines 152, 200, 349–351
* **Issue:** Apple `Compression` (`COMPRESSION_ZLIB`) handles raw DEFLATE only. Gzip header/trailer parsing and CRC32 verification are not provided.
* **Recommendation:** Link system `libz` (available on macOS) or explicitly implement gzip framing + CRC32 around `Compression`.

### 1.3 AES-KDF Is Not Available in CryptoKit
* **Reference:** line 49, Goal 1 (line 24)
* **Issue:** AES-KDF is N rounds of AES-256-ECB; CryptoKit exposes no ECB mode. KDBX4 files may also use AES-KDF, but Goal 1 lists only Argon2.
* **Recommendation:** Implement AES-KDF with `CCCrypt` (`kCCOptionECBMode`), and state whether AES-KDF databases are supported.

### 1.4 libargon2 "Native SIMD" Claim on Apple Silicon
* **Reference:** lines 45, 147, 248
* **Issue:** Reference `libargon2` optimized path (`opt.c`) uses x86 SSE/AVX intrinsics. On ARM64 it builds the portable `ref.c`. Still adequate, but the SIMD claim is false on Apple Silicon.
* **Recommendation:** Remove the SIMD claim or evaluate a NEON-optimized fork; benchmark on M-series hardware.

### 1.5 Incomplete Keyfile Rules
* **Reference:** lines 25, 146
* **Issue:** KeePass keyfile semantics: XML v1/v2; 32-byte binary used **raw**; 64-char hex file decoded as hex; **any other file is SHA-256 hashed**. Arbitrary-file keyfiles are common and not covered.
* **Recommendation:** Specify all four cases and add fixtures for each.

### 1.6 Unlock Latency NFR Not Controllable
* **Reference:** line 268
* **Issue:** Argon2 cost is set by the database (often tuned to ~1 s on the creating machine). The app cannot guarantee 750 ms.
* **Recommendation:** Rephrase as "KDF overhead within X% of reference libargon2 for the database's parameters", with progress UI for slow cases.

---

## 2. Data Integrity on Save (Phase 3)

### 2.1 Round-Trip Fidelity (Blocking for Phase 3)
* **Reference:** lines 157–159, 356–368
* **Issue:** Slim value-type models (`Vault`, `Group`, `Entry`) don't cover entry History, `CustomData`, AutoType, `DeletedObjects`, custom icons, attachment binaries, or KeePassXC-specific elements. Parse → model → save silently drops them.
* **Recommendation:** Preserve unknown XML nodes (or retain the raw tree and patch it). Add round-trip tests: parse → save → semantic diff against KeePassXC/KeePass 2.x fixtures. Create History entries on edit.

### 2.2 Per-Save Randomness
* **Issue:** Not specified that each save regenerates master seed, encryption IV, and inner stream key.
* **Recommendation:** Document in `PersistenceService` and test that two consecutive saves produce different seeds/IVs.

### 2.3 Backup Location Contradiction & Retention
* **Reference:** lines 222–223
* **Issue:** Step 4 writes backups to Application Support, but step 5 still passes `backupItemName` to `replaceItemAt`, which creates a sibling file in the (possibly cloud-synced) folder. No retention limit; old backups preserve rotated passwords indefinitely.
* **Recommendation:** Pass `nil` for `backupItemName`; define rolling retention (e.g., last N or N days) and a user-facing purge option.

### 2.4 External Change With Unsaved Local Edits
* **Reference:** CUJ 5 (lines 80–83)
* **Issue:** Merge is a non-goal, but no policy exists when the file changes externally while local edits are unsaved.
* **Recommendation:** Block overwrite and offer "Reload (discard edits)" or "Save as Copy".

---

## 3. UX

### 3.1 Shortcut Conflicts With Focused Search Field
* **Reference:** CUJ 3 (lines 67–73)
* **Issue:** Search field is focused by default, yet `Space` opens the inspector (breaks typing multi-word queries) and `Cmd+C` copies the password (breaks copying selected search text).
* **Recommendation:** `Enter` / `Cmd+Shift+C` for password, `Cmd+B` for username, `Cmd+I` or `→` for inspector; standard `Cmd+C` behaves normally when text is selected.

### 3.2 Two UI Surfaces in Phase 1
* **Reference:** lines 402–410
* **Issue:** Spotlight-style command bar (requires AppKit `NSPanel` bridging) plus three-pane split view doubles MVP UI scope.
* **Recommendation:** Ship one surface in Phase 1 (split view with focused search), add the floating command bar in Phase 2 alongside the global hotkey.

### 3.3 Universal Clipboard Leakage
* **Reference:** Goal 5, `PasteboardService`
* **Issue:** Concealed types do not stop Handoff/Universal Clipboard syncing secrets to nearby devices.
* **Recommendation:** Call `NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)` before writing secrets.

### 3.4 Double Biometric Prompt & Non-Touch-ID Macs
* **Reference:** CUJ 2 (lines 62–65), `BiometricService`
* **Issue:** Evaluating `LAContext` and then reading a biometry-protected Keychain item can prompt twice. Desktop Macs without a Touch ID keyboard are not addressed.
* **Recommendation:** Pass the evaluated context via `kSecUseAuthenticationContext`. Hide the Touch ID option when `canEvaluatePolicy` fails; consider Apple Watch unlock.

### 3.5 Clear Errors for Unsupported Files
* **Issue:** KDBX 3.1 (still common), Twofish cipher (supported by KeePassXC for KDBX4), and `.kdb` files will fail with generic parse errors.
* **Recommendation:** Detect version/cipher from the header and show actionable messages (e.g., "Upgrade this database to KDBX4 in KeePassXC").

---

## 4. Platform & Packaging

### 4.1 SPM Cannot Produce the App Bundle
* **Reference:** lines 303–308
* **Issue:** An SPM executable produces no `.app` bundle, Info.plist, signed entitlements, or provisioning profile. `com.apple.security.keychain` is not a real entitlement. The Data Protection Keychain requires `keychain-access-groups`, a Team ID, and a provisioning profile.
* **Recommendation:** Add a thin Xcode app target (or bundling script) that depends on the SPM libraries. Decide distribution (Mac App Store vs. notarized Developer ID) and list it under Open Questions.

### 4.2 Secure Enclave Wording
* **Reference:** lines 27, 162
* **Issue:** Generic password items are not stored in the Secure Enclave; the SE only enforces the biometric access control.
* **Recommendation:** Correct the wording to avoid overstating guarantees.

### 4.3 `mlock()` Page Granularity
* **Reference:** lines 155, 331–333
* **Issue:** `mlock()` pins whole pages; thousands of small `SecureBytes` allocations exhaust `RLIMIT_MEMLOCK` quickly.
* **Recommendation:** Use a single locked arena/slab allocator. State that memory protection is best-effort: the decompressed XML buffer and unprotected fields (usernames, notes) live in normal heap memory.

---

## 5. Process & Document Hygiene

* **Naming:** "MacPass" collides with the existing open-source Objective-C app rejected in Alternative 1 (bundle ID, Keychain service names, search discoverability). Choose a distinct name.
* **Open Questions:** "None" is premature. Still open: project name, distribution channel, AES-KDF support, KDBX 3.1 handling, backup retention.
* **Testing:** Add parser fuzzing (untrusted binary input) and multi-client fixtures (KeePassXC, KeePass 2.x, Strongbox, KeePassium). Prioritize these over the 85% coverage target.
* **Memory NFR:** 35 MB idle is likely unrealistic for SwiftUI (~50 MB typical). Measure in Phase 1 before committing.
* **Implementation Plan:** The per-file list (lines 300–439) is low-signal; module responsibilities suffice.

## Priority Order

1. Inner header (1.1), gzip (1.2), round-trip fidelity (2.1) — functional / data-loss blockers.
2. Packaging & entitlements (4.1), shortcut conflicts (3.1), AES-KDF (1.3), keyfiles (1.5).
3. Remaining items.
