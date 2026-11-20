# Latchkee: Native macOS KDBX4 Client

*   **Author:** EGM Draft
*   **Status:** Proposed
*   **Date:** 2026-11-19 (Phase 4 added 2026-11-20)

--------------------------------------------------------------------------------

## Overview

Latchkee is a native macOS KeePass client written in Swift and SwiftUI targeting macOS 14 Sonoma and later. It opens local KDBX 4.0 and 4.1 databases, unlocks them with Touch ID, searches entries in memory, and copies secrets to the clipboard in a way that clipboard history tools and other devices do not keep. The application operates strictly within the macOS App Sandbox using Security-Scoped Bookmarks. The architecture explicitly excludes browser extensions, legacy KDBv1 formats, and complex multi-master synchronization engines to keep the codebase small, auditable, and secure.

## The Problem

Mac users relying on the KeePass (`.kdbx`) format face significant operational compromises:
* Existing native open-source clients (such as the original Objective-C MacPass app) carry substantial maintenance debt, lack modern Swift concurrency, and lack biometric Touch ID integration.
* Cross-platform tools (such as KeePassXC) rely on Qt, resulting in non-standard UI ergonomics, larger resource footprints, and an inability to use macOS-specific pasteboard privacy markers.
* Commercial mobile-first alternatives (such as Strongbox and KeePassium) introduce proprietary freemium tiers, subscription management, and unnecessary sync infrastructure.

This project delivers a focused, open-source, single-purpose macOS utility that provides local KDBX4 access adhering to Apple's Human Interface Guidelines, security model, and App Sandbox.

## Goals

*   **Goal 1:** Open KDBX 4.0 and 4.1 databases that use Argon2d, Argon2id, or AES-KDF for key derivation and AES-256-CBC or ChaCha20 for encryption. These cover the defaults of KeePassXC, KeePass 2.x, Strongbox, and KeePassium.
*   **Goal 2:** Accept every keyfile kind KeePass accepts: XML v1/v2, 32-byte raw binary, 64-character hex, and any other file (hashed with SHA-256).
*   **Goal 3:** Search titles, usernames, URLs, and notes in memory and return results within 5 ms for 5,000 entries. Passwords are never part of the search index.
*   **Goal 4:** Unlock with Touch ID. The stored credential stops working when a fingerprint is added or removed, and the user must type the master password again. Macs without Touch ID hide the option and use the master password.
*   **Goal 5:** Copy secrets so that clipboard history tools (Raycast, Alfred, Maccy) skip them and Universal Clipboard does not send them to other devices. Clear the clipboard after 30 seconds, but only if the user has not copied something else since.
*   **Goal 6:** Run inside the macOS App Sandbox. Remember the user's database across restarts and provide a global hotkey without asking for Accessibility permission.
*   **Goal 7:** Never leave a half-written or truncated database on disk, even on crash or power loss, and keep the last 10 versions as local backups outside any cloud-synced folder.
*   **Goal 8:** Saving an unchanged database loses no data: every element written by another KeePass client, including History, CustomData, attachments, and custom icons, is written back.

## Non-Goals

*   **Non-Goal 1:** Browser extension integration, local WebSocket servers, or IPC sockets (e.g., KeePassXC-browser or KeePassHTTP protocols).
*   **Non-Goal 2:** KeePass 1.x (`.kdb`) files and the Twofish cipher (offered by KeePassXC for KDBX4). The app reads the file header, recognizes these cases, and tells the user what the file uses and how to convert it, instead of failing with a generic error.
*   **Non-Goal 3:** Three-way merge algorithms or custom cloud synchronization conflict resolvers.
*   **Non-Goal 4:** Remote network calls, background update daemons, or telemetry collection.

## Open Questions

Phases 1–3 have none open. Phase 4:

*   **Question 1 (Audience for the first signed build):** Is the Phase 4.5 build for the owner only, or a public download? A public release adds the Decision 12 name check, a license, a README written for strangers, and a place to host the DMG (GitHub Releases). Proposed: owner only first; going public is a separate decision.
*   **Question 2 (Large attachments):** Decision 14 warns when one attachment is over 10 MB and sets no hard limit. Is 10 MB the right warning point?
*   **Question 3 (Order):** Phase 4.5 (signing and notarization) depends on nothing else in Phase 4. Should it move first, so the owner runs a notarized build while 4.1–4.4 are built?

## Resolved Technical Decisions & Phasing

*   **Decision 1 (Argon2 Engine):** Vendor reference `libargon2` as a self-contained static C target inside Swift Package Manager (`CArgon2`). On ARM64 (Apple Silicon), this builds the portable path (`ref.c`), avoiding invalid claims of x86 SIMD assembly while delivering native C speeds sufficient for responsive unlocks.
*   **Decision 2 (Ciphers, KDF & Decompression):**
    *   `CommonCrypto` (`CCCrypt`) handles AES-256-CBC (with PKCS#7 padding) and AES-KDF (with `kCCOptionECBMode`).
    *   Raw RFC 7539 `ChaCha20` and `Salsa20` implementations handle payload decryption and inner protected stream decryption.
    *   System `libz` (`zlib`) handles gzip decompression and CRC32 verification, replacing Apple `Compression` framework (which only supports raw DEFLATE).
*   **Decision 3 (KDBX4 Inner Header Processing):** The payload stream between gzip decompression and XML parsing contains a binary TLV **inner header** (`0x01` stream cipher ID, `0x02` inner stream key, `0x03` binary attachments, `0x00` end header). The inner stream key is extracted here to decrypt inner protected values in the XML payload.
*   **Decision 4 (Phased Roadmap):**
    *   **Phase 1 (Read-Only MVP):** KDBX4 binary header parsing, HMAC block stream verification, inner header parsing, Argon2/AES-KDF/AES/ChaCha20 decryption, gzip decompression via `libz`, offline XML parsing, in-memory fuzzy search, and single-surface 3-pane SwiftUI list/inspector.
    *   **Phase 2 (Platform Integration):** Touch ID enrollment via Keychain (`BiometryCurrentSet`) with single-prompt `LAContext` reuse, Security-Scoped Bookmarks, Carbon global hotkey, floating command bar, auto-lock on idle/sleep, and pasteboard concealment with `currentHostOnly` and `changeCount` auto-clear.
    *   **Phase 3 (Mutations & Persistence):** Entry editing on the kept XML node tree (retaining unknown nodes, `History`, custom icons), per-save cryptographic randomness, password generation, atomic saving through the system item-replacement folder, and local backup snapshotting in `Application Support`.
    *   **Phase 4 (Completion & Release):** Meet the release gates Phases 1–3 promised but did not reach (missing fixtures, mutation fuzzing, memory measurement, inner stream key in `SecureBytes`); edit custom fields, groups, and attachments; then a Developer ID–signed, notarized DMG.
*   **Decision 5 (Saving Inside the Sandbox):** A bookmark to a user-selected file does not allow creating files next to it. The app writes the new database into a temporary folder the system provides on the same volume (`FileManager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: databaseURL, create: true)`), then swaps it in with `replaceItemAt` inside a coordinated write. Because the swap gives the file a new identity on disk, the app re-creates the Security-Scoped Bookmark after every save. If the temporary folder is on a different volume than the database (possible with some File Provider cloud folders), the swap would not be atomic, so the app refuses the save and offers "Save as copy" through `NSSavePanel`.
*   **Decision 6 (XML Node Tree as the Saved Copy):** `Foundation.XMLParser` reports elements as events and builds no tree, so the parser builds a small node tree itself (element name, attributes in original order, children in original order, text). Protected values (`Protected="True"`) are stored in the tree as handles to `SecureBytes`, never as text. This tree is the copy written back on save. `Vault`, `Group`, and `Entry` are read-only views over the tree; edits change tree nodes. A matching `XMLTreeWriter` serializes the tree, re-encrypting protected values in document order with the new inner stream key.
*   **Decision 7 (Touch ID Only):** The Keychain item uses the access rule `.biometryCurrentSet` only. Apple Watch and the Mac login password are not accepted, so adding or removing a fingerprint always invalidates quick unlock. Macs without Touch ID use the master password.
*   **Decision 8 (Network Volumes such as NFS):** Decision 5 applies to databases on local disks and cloud folders under `~/Library/CloudStorage` (OneDrive, iCloud Drive, Dropbox). When `URLResourceKey.volumeIsLocalKey` is `false` (NFS, SMB), the app instead asks the user to grant the database's folder through `NSOpenPanel` and stores a folder bookmark. Saving writes a temporary file next to the database (`.<name>.kdbx.tmp-<uuid>`), calls `fsync`, and renames it over the original with `rename(2)`, which the NFS server performs atomically within one directory. `NSFilePresenter` and FSEvents do not see changes made by other machines, so the app records the file's modification date, size, and SHA-256 at load time, re-checks them when the app becomes active, and checks them again immediately before every save; if they differ, the save is refused and the conflict sheet from CUJ 5 is shown. This path deliberately does not use `NSFileCoordinator`: coordination only covers processes on the same Mac, so it adds nothing against other machines and can stall on network mounts; the pre-save check is the protection. Limitation: a second machine can still write between the final check and the rename (a window of milliseconds); the app has no cross-machine lock.
*   **Decision 9 (Edits Stay in Memory Until Save):** Most use is reading. After unlock, all reads come from memory; the original file is not touched again until the user saves. Edits change the in-memory node tree only. There is no autosave and no on-disk working copy; the original is written only when the user chooses Save (`⌘S`), using Decision 5 or Decision 8. Closing, locking, or quitting with unsaved edits shows "Save / Discard / Cancel". Consequence: unsaved edits are lost if the app crashes, and the database cannot be opened while its NFS volume is unmounted.
*   **Decision 10 (Distribution):** Direct download only, signed with Developer ID and notarized; personal use first. The Mac App Store is not targeted. Touch ID storage needs the `keychain-access-groups` entitlement, which needs a provisioning profile; the owner already has an Apple Developer Program membership, so Developer ID signing, notarization, and a Developer ID provisioning profile with `keychain-access-groups` are available from the first build. No fallback build without Touch ID is needed.
*   **Decision 11 (KDBX 3.1 Files):** Rejected with an actionable message; KDBX 3.1 parsing is not planned. Message: "This database uses the older KDBX 3.1 format. Make a backup, then convert it to KDBX 4 in KeePassXC or KeePass 2.x (choose Argon2 as the key derivation function in the database security settings) and open it again. Before converting, check that every other app you use with this database supports KDBX 4." The message names no menu paths, because those change between client versions.
*   **Decision 12 (Name):** The project is named **Latchkee**, avoiding the clash with the existing Objective-C MacPass app and the Apple "Mac" trademark. It does not say "KeePass", so the tagline and README state "KeePass (KDBX 4) client for macOS". Bundle identifier `<reverse-domain>.latchkee`; module prefix `Latchkee`. Before the first public release, check GitHub and the web for existing apps named Latchkee.
*   **Decision 13 (Attachment Pool Rebuilt at Save, Phase 4):** Edits never renumber the inner-header pool in place. Adding a file appends its bytes to the pool, or reuses an existing pool item with the same SHA-256, and writes `<Binary><Key>name</Key><Value Ref="n"/></Binary>` into the entry. Removing an attachment removes only the entry's reference. History versions keep their own references, so removed bytes stay in the file while any History version still points to them. At save, if the pool or any reference changed in this session, the writer compacts: it walks the tree in document order (entries, then each entry's History), keeps the pool items that are referenced in first-use order, merges identical items, rewrites every `Ref`, and drops unreferenced items, as KeePass 2.x and KeePassXC do. If nothing about attachments changed, the pool is written unchanged as in Phase 3, so Goal 8 still holds byte for byte. New pool items use the protection flag observed in the KeePassXC attachment fixture (recorded in `Fixtures/README.md`).
*   **Decision 14 (Attachments Leave Only Through a Save Panel, Phase 4):** Attachments are added with `NSOpenPanel` or by dropping a file on the editor, and leave the app only through Export… (`NSSavePanel`). There is no Open, Quick Look, or drag-out: each would write the decrypted file to a temporary folder the user cannot see or clean up. Adding a file over 10 MB shows a warning, because the whole database is held in memory, rewritten on every save, and uploaded again by sync clients; there is no hard limit (Open Question 2). Attachment bytes live in ordinary memory: they are released on lock but, like unprotected fields, cannot be wiped (see CUJ 4).
*   **Decision 15 (Group Edits, Phase 4):** New Group, rename, notes, and icon edit the group node and set `Times/LastModificationTime`; groups have no History in KDBX. Moving a group or entry by drag sets `LocationChanged` and, in KDBX 4.1, `PreviousParentGroup`. A group cannot move into itself or a descendant, the root group cannot move or be deleted, and the Recycle Bin cannot move. Deleting a group moves it with everything in it to the Recycle Bin; deleting it inside the bin, or when the bin is off, removes it and adds a `DeletedObjects` record for the group and for every group and entry under it, so other clients drop them on merge. Empty Recycle Bin is the same permanent delete for each child of the bin and asks first.
*   **Decision 16 (Custom Fields, Phase 4):** The entry editor gains a Fields section: add, rename, change, remove, and mark as protected (`Protected="True"`, stored as `SecureBytes`). Names must be non-empty, unique in the entry, and not one of the five standard names (`Title`, `UserName`, `Password`, `URL`, `Notes`). Renaming keeps the field's position. Field changes go through the same History snapshot as any other entry edit.
*   **Decision 17 (Release Build, Phase 4):** Debug keeps Automatic signing with the Apple Development certificate. The Release configuration signs manually with the Developer ID Application certificate and a Developer ID provisioning profile that carries `keychain-access-groups` (Decision 10). `scripts/release.sh` archives, exports, builds a DMG with `hdiutil`, submits it with `xcrun notarytool submit --keychain-profile … --wait`, and staples the ticket. It runs on the owner's Mac only: signing identities and notary credentials never go into CI or the repository. The version comes from the git tag (`vX.Y.Z` → `MARKETING_VERSION`; build number = commit count). There is no updater (Non-Goal 4); new versions are downloaded by hand.

## Critical User Journeys (CUJs)

### CUJ 1: First-Time Database Unlock and Touch ID Enrollment
*   **Given**: A `.kdbx` file selected via `NSOpenPanel` inside the macOS App Sandbox.
*   **When**: The user provides their Master Password (and optional Keyfile) and checks "Enable Touch ID".
*   **Then**: The app resolves the composite key (evaluating XML, 32-byte raw binary, 64-char hex, or arbitrary hashed files), verifies header and payload HMAC-SHA256 blocks, extracts the inner header, decrypts the database, saves a Security-Scoped Bookmark for future launches, and stores the composite key in Keychain protected by `kSecAccessControlBiometryCurrentSet`. The vault opens with the search field focused.

### CUJ 2: Quick Unlock with Touch ID & Biometric Fallback
*   **Given**: A previously enrolled database whose Security-Scoped Bookmark is stored locally.
*   **When**: The user opens the app or activates it via the global hotkey.
*   **Then**: The app reads the Keychain item, passing an `LAContext` with a localized reason via `kSecUseAuthenticationContext`. The Keychain read itself shows the single Touch ID prompt; the app does not call `evaluatePolicy` separately. On success the composite key is returned and the vault unlocks. If Touch ID fails, is cancelled, or biometrics are invalidated by new fingerprint enrollment, the UI falls back to the Master Password prompt. On Macs lacking biometric hardware, the Touch ID toggle is hidden.

### CUJ 3: Fast Search, Username Copy, and Concealed Password Copy
*   **Given**: An unlocked database displayed in Latchkee.
*   **When**: The user searches for a service and uses keyboard shortcuts:
    *   Typing in the search field supports multi-word queries with standard `Space` functionality.
    *   Standard `Cmd+C` copies selected search text when text is highlighted.
    *   `Cmd+B`: Copies username to the clipboard.
    *   `Enter` or `Cmd+Shift+C`: Copies password with `prepareForNewContents(with: .currentHostOnly)` and tags `org.nspasteboard.ConcealedType` and `org.nspasteboard.AutoGeneratedType`, captures `pasteboard.changeCount`, starts a 30-second timer, and minimizes/hides the window.
    *   `Cmd+I` (anywhere in the window) or `Right Arrow` (only while the entry list has focus; in the search field it moves the text cursor): Opens the Entry Inspector panel to view metadata, notes, and an obscured password field with a manual Reveal toggle.
*   **Then**: Clipboard history managers (Raycast, Alfred, Maccy) and Universal Clipboard (Handoff) ignore the secret. After 30 seconds, the pasteboard is cleared only if `changeCount` remains identical.

### CUJ 4: Inactivity Auto-Lock and Sleep Hygiene
*   **Given**: An unlocked vault in memory.
*   **When**: The configured idle timeout expires (e.g., 5 minutes), the Mac enters system sleep, or the user presses `Cmd+L`.
*   **Then**:
    *   `SecureBytes` buffers (passwords, protected values, derived keys) are wiped with `memset_s`.
    *   The XML node tree, the `SearchIndex`, all `EntryReference` projections, and any password revealed in the inspector are released.
    *   Any concealed clipboard item written by the app is cleared immediately.
    *   The UI returns to the locked state.
    *   Limitation: unprotected fields (usernames, URLs, notes) were held as ordinary Swift `String` values. They are released but cannot be wiped, and may remain in freed memory until it is reused.

### CUJ 5: External Sync Conflict Detection & Local Edit Protection
*   **Given**: An open database. On local and cloud folders it is monitored via `NSFilePresenter`. On network volumes (NFS, SMB) the app compares the modification date, size, and SHA-256 recorded at load time (Decision 8).
*   **When**: An external sync client (e.g., OneDrive, iCloud Drive) or another machine on the network volume updates the `.kdbx` file. On network volumes this is detected when the app becomes active and immediately before every save.
*   **Then**:
    *   If no local edits are pending: `NSFilePresenter.presentedItemDidChange()` presents an in-app banner: *"Database updated externally. Reload now?"*.
    *   If unsaved local edits exist: The application blocks automatic overwrite and displays a conflict sheet offering *"Reload from disk (discard unsaved edits)"* or *"Save as copy"*.

### CUJ 6: Attach and Export a File (Phase 4)
*   **Given**: An unlocked database and an entry open in the editor.
*   **When**: The user drops a PDF on the Attachments section (or clicks Add File…), clicks Done, and saves with `⌘S`. Later they select the attachment and click Export….
*   **Then**: The entry lists the file with its size; the saved database opens in KeePassXC with the same file, byte for byte (Decision 13). Export writes the file only where the user chose in the save panel; nothing is written to a temporary folder (Decision 14). Removing the attachment later keeps it in the entry's previous version in History.

### CUJ 7: Reorganize Groups (Phase 4)
*   **Given**: An unlocked database.
*   **When**: The user creates a group "Banking" from the sidebar, drags three entries and a subgroup into it, deletes an old group, and later empties the Recycle Bin.
*   **Then**: Each move records where the item came from (Decision 15); the deleted group and everything in it appear in the Recycle Bin until it is emptied; emptying asks first, then records every removed group and entry in `DeletedObjects`. KeePassXC shows the same tree after saving.

--------------------------------------------------------------------------------

## Technical Plan (Architecture)

### Architectural Overview

Latchkee is partitioned into a thin Xcode application wrapper embedding modular Swift packages enforcing strict isolation between low-level cryptographic parsing, domain models, OS security integrations, and SwiftUI views.

```mermaid
flowchart TD
    subgraph Storage ["Storage & Sandbox"]
        File[".kdbx Database File"]
        Bookmark["Security-Scoped Bookmark"]
        LocalBackup["~/Library/Application Support/Latchkee/Backups/"]
        ReplaceDir["System Item-Replacement Folder (same volume)"]
    end

    subgraph SecurityFramework ["macOS Platform Services"]
        LAContext["LAContext (Touch ID)"]
        Keychain["Keychain (BiometryCurrentSet + Context Reuse)"]
        Pasteboard["NSPasteboard (currentHostOnly + Concealed)"]
        CarbonHotKey["Carbon RegisterEventHotKey"]
    end

    subgraph CoreEngine ["LatchkeeCore & LatchkeeModel"]
        KDBXParser["KDBX4 Header & Block Parser"]
        Argon2["CArgon2 (SPM Static Target)"]
        AESKDF["AES-KDF Engine (CommonCrypto ECB)"]
        CommonCrypto["CommonCrypto (AES-256-CBC)"]
        RawChaCha["ChaCha20 & Salsa20 Ciphers"]
        LibZ["system libz (Gzip Decompression)"]
        InnerHeader["Inner Header Parser (TLV Attachments & Stream Key)"]
        XMLParser["Foundation.XMLParser (XXE Disabled) + Node Tree Builder"]
        VaultActor["Vault State Actor (SecureBytes + XML Node Tree)"]
        TreeWriter["XMLTreeWriter (Phase 3)"]
    end

    subgraph UI ["LatchkeeApp (SwiftUI)"]
        SplitView["Vault Split View (Phase 1)"]
        CommandBar["Floating Command Bar (Phase 2)"]
        Inspector["Entry Inspector & Reveal"]
    end

    Bookmark -->|startAccessingSecurityScopedResource| File
    File -->|Read via NSFileCoordinator| KDBXParser
    KDBXParser --> Argon2
    KDBXParser --> AESKDF
    Argon2 --> CommonCrypto
    Argon2 --> RawChaCha
    AESKDF --> CommonCrypto
    AESKDF --> RawChaCha
    CommonCrypto --> LibZ
    RawChaCha --> LibZ
    LibZ --> InnerHeader
    InnerHeader --> XMLParser
    XMLParser --> VaultActor
    LAContext -->|Biometric Validation| Keychain
    Keychain -->|kSecUseAuthenticationContext| VaultActor
    CarbonHotKey -->|Toggle App Window| SplitView
    VaultActor --> SplitView
    VaultActor --> CommandBar
    VaultActor --> Inspector
    SplitView -->|Concealed Copy| Pasteboard
    VaultActor --> TreeWriter
    TreeWriter -->|Write encrypted temp file| ReplaceDir
    ReplaceDir -->|replaceItemAt inside coordinated write| File
    File -.->|Pre-save snapshot copy| LocalBackup
    File -->|Re-create after save| Bookmark
```

### Module Decomposition

The project is an Xcode app target that depends on five SPM library targets (`CArgon2`, `LatchkeeCore`, `LatchkeeModel`, `LatchkeeSecurity`, `LatchkeeSearch`). The app target is not an SPM target.

1. **`LatchkeeApp` (Xcode App Target)**:
   * **App Wrapper**: Manages macOS App Sandbox entitlements (`com.apple.security.app-sandbox`, `com.apple.security.files.user-selected.read-write`, `keychain-access-groups`), code signing, provisioning profiles, and `.app` bundle structure.
   * **Views**: SwiftUI views targeting macOS 14+. Phase 1 ships the primary 3-pane split view with persistent search bar. Phase 2 introduces the floating Spotlight-style command bar.
   * **View Models**: `VaultViewModel` handling lifecycle states (`locked`, `authenticating`, `unlocked`, `lockedByInactivity`).
   * **File Coordination**: Manages `NSFilePresenter` registration to detect external cloud sync updates and manage unsaved edit conflicts.

2. **`LatchkeeCore`**:
   * **Binary Header Parser**: Reads KDBX 4.0 and 4.1 signatures (`0x9AA2D903`, `0xB54BFB67`), parses dynamic TLV headers, and verifies header SHA-256 and HMAC-SHA256 digests. Detects KDBX 3.1 and legacy `.kdb` headers and throws specific actionable migration errors.
   * **Key Composite Derivation**: Supports full KeePass keyfile semantics: XML v1/v2, 32-byte raw binary, 64-char hex strings, and arbitrary hashed files, combining them with password SHA-256 into the composite master key.
   * **`CArgon2` Target**: Static C target vendoring reference `libargon2` within the SPM package. Builds portable `ref.c` on ARM64 and optimized path on x86.
   * **AES-KDF Engine**: Computes N rounds of AES-256-ECB using `CommonCrypto` (`CCCrypt` with `kCCOptionECBMode`).
   * **HMAC Block Stream Reader**: Verifies the 32-byte HMAC-SHA256 header on each serialized block before decompression and decryption, rejecting tampered blocks immediately.
   * **Cipher Engine**:
     * `CommonCrypto` (`CCCrypt`) for PKCS#7 padded AES-256-CBC decryption/encryption.
     * RFC 7539 raw `ChaCha20` implementation for unauthenticated payload streams.
     * System `libz` for gzip decompression with CRC32 verification.
     * `InnerHeaderParser`: Extracts inner random stream ID, 64-byte inner stream key, and binary attachments.
     * `ChaCha20` / `Salsa20` stream ciphers for inner protected XML value decryption.
   * **XML Processing**: Uses `Foundation.XMLParser` with `shouldResolveExternalEntities = false` (prevents XXE). A node tree builder turns parser events into `XMLNode` values (name, ordered attributes, ordered children, text). Protected values are decrypted in document order with the inner stream cipher and stored as `SecureBytes` handles, not text. The tree is the copy saved in Phase 3 (Decision 6).
   * **XML Writing (Phase 3)**: `XMLTreeWriter` serializes the node tree, escaping text and attribute values, keeping element and attribute order, and re-encrypting every protected value (including those inside `History`) in document order with the new inner stream key.
   * **Memory Management**: Implements `SecureBytes`, allocating memory with best-effort `mlock()` and guaranteed zeroing on deinitialization via `memset_s`.

3. **`LatchkeeModel`**:
   * **Vault Hierarchy**: `Vault`, `Group`, `Entry`, `CustomField`, and `AttachmentMetadata` are read-only views over the XML node tree, not separate copies. Elements the views do not expose (`History`, `CustomData`, AutoType, `DeletedObjects`, custom icons, unknown elements) stay in the tree untouched. Edits are applied as changes to tree nodes.
   * **Entry References**: Lightweight, non-sensitive index projections containing titles, usernames, URLs, and tags used for fast UI display and searching. Passwords remain in `SecureBytes` until explicitly requested.

4. **`LatchkeeSecurity`**:
   * **`KeychainManager`**: Stores composite keys directly as `kSecClassGenericPassword` items in the Data Protection Keychain protected by `kSecAccessControlBiometryCurrentSet` (Touch ID only, Decision 7) and `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`. Reads pass an `LAContext` with a localized reason via `kSecUseAuthenticationContext`; the read shows the only Touch ID prompt.
   * **`BiometricService`**: Uses `LAContext.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics)` to decide whether to show the Touch ID option, and maps `LAError` codes (cancel, lockout, biometry changed) to the master password fallback. It does not show prompts itself.
   * **`PasteboardService`**: Calls `NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)` to block Universal Clipboard broadcast. Writes credentials with `org.nspasteboard.ConcealedType` and `org.nspasteboard.AutoGeneratedType`. Records `changeCount` and clears after 30 seconds only if unchanged. Also clears on vault lock or app termination.
   * **`HotKeyService`**: Implements Carbon `RegisterEventHotKey` to provide a global toggle hotkey that operates reliably inside the App Sandbox without requiring Accessibility permissions.
   * **`BookmarkManager`**: Serializes and resolves Security-Scoped Bookmarks using `URL.bookmarkData(options: .withSecurityScope)` to retain database access across application restarts. Stores a file bookmark for local and cloud folders, and a folder bookmark for network volumes (Decision 8). If a network volume is not mounted, resolution fails and the UI shows "Volume not available" with a retry, rather than asking the user to pick the file again. Re-creates the bookmark after every save (the swap changes the file's identity) and whenever resolution reports `bookmarkDataIsStale`.

5. **`LatchkeeSearch`**:
   * **`SearchIndex` Actor**: In-memory tokenized index evaluating entry titles, usernames, URLs, and notes. Performs sub-millisecond prefix and fuzzy matching. Excludes password bytes from the index entirely.

### Cryptographic Pipeline Detail

```text
[Master Password UTF-8 + Keyfile (XML / Binary / Hex / Hashed)]
                    │
                    ▼
       [Composite Key = SHA-256(H(Pass) + H(Key))]
                    │
                    ▼
┌────────────────────────────────────────────────────────┐
│ Task.detached(priority: .userInitiated)                │
│ CArgon2 (portable ref.c) or CommonCrypto AES-KDF (ECB) │
└────────────────────────────────────────────────────────┘
                    │
                    ▼ Master Encryption & HMAC Keys
┌────────────────────────────────────────────────────────┐
│ 1. Verify Header HMAC-SHA256 (Abort if invalid)        │
│ 2. Verify Payload Block Stream HMAC-SHA256             │
│    (32-byte HMAC + 4-byte Length + Ciphertext Blocks)  │
└────────────────────────────────────────────────────────┘
                    │
                    ▼ Verified Ciphertext Stream
┌────────────────────────────────────────────────────────┐
│ Decrypt: CommonCrypto (AES-CBC) or Raw ChaCha20        │
│ Decompress: System libz (Gzip header + CRC32 check)    │
└────────────────────────────────────────────────────────┘
                    │
                    ▼ Decompressed Payload Stream
┌────────────────────────────────────────────────────────┐
│ Parse Binary Inner Header:                             │
│   - Inner Random Stream Cipher ID                      │
│   - 64-byte Inner Random Stream Key                    │
│   - Binary Attachment Pool                             │
└────────────────────────────────────────────────────────┘
                    │
                    ▼ Raw XML Stream
┌────────────────────────────────────────────────────────┐
│ Foundation.XMLParser (External Entities Disabled)      │
│ Decrypt Inner Protected Values (ChaCha20 / Salsa20)    │
│ Build XML node tree (protected = SecureBytes handles)  │
└────────────────────────────────────────────────────────┘
                    │
                    ▼
┌────────────────────────────────────────────────────────┐
│ Populate VaultActor (SecureBytes + mlock + memset_s)   │
└────────────────────────────────────────────────────────┘
```

### File Synchronization & Atomic Persistence

* **Read Safety**: Files are opened within `NSFileCoordinator.coordinate(readingItemAt:options:.withoutChanges)`. An `NSFilePresenter` observes changes and alerts the user if cloud storage clients update the file remotely.
* **Write Safety (Phase 3)**:
  1. **Record history before the edit:** copy the entry's current node (without its own `History`) into its `History` element, then apply the edit to the tree and set `LastModificationTime`. Trim `History` to the database's `HistoryMaxItems` and `HistoryMaxSize` (from `Meta`), removing the oldest first.
  2. **Fresh randomness:** generate a new master seed, encryption IV, and inner random stream key.
  3. **Serialize:** `XMLTreeWriter` writes the tree, re-encrypting all protected values in document order; build the inner header, compress with `libz`, encrypt, and frame into HMAC blocks.
  4. **Check for outside changes and get a temporary location:**
     * Compare the file's current modification date, size, and SHA-256 with the values recorded at load; if they differ, stop and show the CUJ 5 conflict sheet.
     * Local and cloud folders (Decision 5): request `.itemReplacementDirectory` appropriate for the database URL. If its volume differs from the database's volume (compare `URLResourceKey.volumeIdentifierKey`), stop and offer "Save as copy".
     * Network volumes (Decision 8): use `.<name>.kdbx.tmp-<uuid>` in the granted folder; steps 7–9 use `rename(2)` and the folder bookmark instead.
  5. **Write and flush:** write the encrypted stream to a file in that folder and call `fsync`.
  6. **Back up:** copy the current database to `~/Library/Application Support/Latchkee/Backups/` with a timestamp; delete the oldest so at most 10 remain.
  7. **Swap:** inside `NSFileCoordinator.coordinate(writingItemAt:options:.forReplacing)`, call `FileManager.default.replaceItemAt(_:withItemAt:backupItemName:options:)` with `backupItemName: nil`.
  8. **Re-bookmark:** create a new Security-Scoped Bookmark for the database URL and store it.
  9. **Clean up:** remove the temporary folder.

--------------------------------------------------------------------------------

## Alternatives Considered

### Alternative 1: Modernize the Existing Objective-C MacPass Codebase
*   **Pros**: Reuses tested KDBX parsing and AppKit UI, and has an existing user base.
*   **Cons**: Large Objective-C codebase with no Swift concurrency checking; adding Touch ID Keychain unlock and sandboxing means reworking much of it.
*   **Reason for Rejection**: The work to bring it to Swift 6 and the sandbox is larger than writing a focused KDBX4-only client for macOS 14+.

### Alternative 2: Use KeePassXC (Qt / C++)
*   **Pros**: Actively maintained, cross-platform, handles many KDBX edge cases.
*   **Cons**: Qt controls do not follow macOS conventions; larger memory footprint; does not tag clipboard items with `org.nspasteboard.ConcealedType`.
*   **Reason for Rejection**: Does not deliver the native macOS behaviour and clipboard handling this project is for.

### Alternative 3: Use Strongbox or KeePassium
*   **Pros**: Native Swift apps with Touch ID and AutoFill.
*   **Cons**: Key features sit behind subscriptions; partly closed source; mobile-first sync features this user does not need.
*   **Reason for Rejection**: The goal is an open, auditable personal tool without subscriptions.

### Alternative 4: Pure Swift Argon2
*   **Pros**: No C target in the package.
*   **Cons**: Unoptimized Swift Argon2 is typically several times slower than the reference C code, adding seconds to unlock on databases tuned for one second.
*   **Reason for Rejection**: Vendoring reference `libargon2` as a static SPM C target keeps the package self-contained at C speed.

### Alternative 5: Electron App (KeeWeb)
*   **Pros**: Cross-platform; fast UI iteration.
*   **Cons**: Hundreds of MB of memory, slower cold start, and a bundled Chromium attack surface.
*   **Reason for Rejection**: Conflicts with the memory target and the small-attack-surface goal.

### Alternative 6: Document-Based Saving (`NSDocument` / `ReferenceFileDocument`) instead of Decision 5
*   **Pros**: AppKit handles sandbox access for the temporary file, coordinated writes, and outside-change alerts, removing most of `PersistenceService` and `FilePresenterService`.
*   **Cons**: Autosave and macOS Versions must be turned off or the system keeps extra encrypted copies outside the 10-backup limit; SwiftUI `DocumentGroup` forces document-style windows that clash with the single-vault window and the Phase 2 command bar.
*   **Reason for Rejection**: Owner chose explicit control over which copies of the database exist.

### Alternative 7: Folder Access for All Databases instead of Decision 5
*   **Pros**: One save path everywhere; the temporary file sits next to the database.
*   **Cons**: Extra grant step for every database; the app can read every file in that folder, often a large shared folder.
*   **Reason for Rejection**: Kept only for network volumes (Decision 8), where the system temporary folder may not be usable.

### Alternative 8: Overwrite in Place, or Read-Only, on Network Volumes instead of Decision 8
*   **Pros**: Overwrite needs no folder grant; read-only keeps a single save path.
*   **Cons**: Overwrite is not atomic and a network drop mid-write damages the file; read-only prevents editing the database where it lives.
*   **Reason for Rejection**: The owner's database sits on NFS and must be editable without risking a damaged file.

### Alternative 9: Apple `XMLDocument` instead of Decision 6
*   **Pros**: Built-in, tested parser and writer; less code.
*   **Cons**: Several times the file size in memory; not `Sendable` under Swift 6; a decrypted value placed in a node becomes a string that cannot be wiped.
*   **Reason for Rejection**: Owner chose a custom tree where secrets can only be `SecureBytes` handles.

### Alternative 10: Typed Swift Model with Unknown-Element Bags instead of Decision 6
*   **Pros**: Clean, `Sendable` Swift types; edits are plain property changes.
*   **Cons**: Unknown attributes on known elements and element order are lost; every new KDBX field (4.1 added Tags, `QualityCheck`, `PreviousParentGroup`) needs a model change or is dropped.
*   **Reason for Rejection**: Conflicts with Goal 8 (no data loss on save).

### Alternative 11: Apple Watch or Mac Login Password Unlock instead of Decision 7
*   **Pros**: Quick unlock on desktop Macs without a Touch ID keyboard.
*   **Cons**: Watch approval is a side-button press and pairing a new Watch does not invalidate the item; the login password makes the Mac password a key to the vault.
*   **Reason for Rejection**: Both weaken the guarantee in Goal 4.

### Alternative 12: On-Disk Working Copy instead of Decision 9
*   **Pros**: Unsaved edits survive a crash; a local copy could be opened read-only while the NFS volume is unmounted.
*   **Cons**: Writing the copy back over the original still needs Decision 5 or 8 and the outside-change check; adds a second encrypted copy of the vault that keeps opening with an old master password until deleted; the copy can go stale while another machine edits the original.
*   **Reason for Rejection**: Use is mostly reading, and reads already come from memory; the extra copy adds risk without removing the hard part of saving.

--------------------------------------------------------------------------------

## Non-Functional Requirements

### Security & Privacy
*   **Memory Zeroization**: Memory allocations containing passwords or derived keys must be held within `SecureBytes`. `SecureBytes` wraps raw memory, calls best-effort `mlock()`, and executes `memset_s` upon deallocation. Non-secret metadata and parsed XML buffers reside in normal heap memory.
*   **Key Protection**: Master keys are never written to disk in plaintext. Touch ID enrollment stores composite keys in the Data Protection Keychain using `kSecAccessControlBiometryCurrentSet`, validated via the hardware Secure Enclave.
*   **Pasteboard Isolation**: Secrets exported to `NSPasteboard` must be isolated from Universal Clipboard via `prepareForNewContents(with: .currentHostOnly)` and tagged with `org.nspasteboard.ConcealedType` and `org.nspasteboard.AutoGeneratedType`.
*   **Sandbox Compliance**: Operates under macOS App Sandbox restrictions (`com.apple.security.app-sandbox`), retaining file access exclusively through user-granted Security-Scoped Bookmarks (`startAccessingSecurityScopedResource()`).
*   **Entity Injection Defense**: `Foundation.XMLParser` runs with `shouldResolveExternalEntities = false` to eliminate XML external entity (XXE) attacks.

### Performance & Latency
*   **Key Derivation**: Key derivation cost is set by the database, not the app. The app runs it off the main thread and shows a progress indicator with a Cancel button. `libargon2` cannot be interrupted mid-run, so Cancel returns the UI to the unlock screen at once and discards the result when the background call finishes.
*   **Search Latency**: Search over 5,000 entries returns ranked results in under 5 ms on Apple Silicon (measured in `SearchIndexTests`).
*   **Memory Footprint**: Idle memory with a 5,000-entry database unlocked stays under 50 MB; measured in Phase 1 with Instruments before it becomes a release gate.

### Reliability & Data Integrity
*   **Round-Trip Fidelity**: Parsing and saving an unchanged database yields zero semantic difference for fixtures from KeePassXC, KeePass 2.x, Strongbox, and KeePassium.
*   **Atomic Writes**: A crash or power loss during save leaves either the old or the new database on disk, never a partial one. Local and cloud folders use the system item-replacement folder and `replaceItemAt` (Decision 5); network volumes use a temporary file next to the database and `rename(2)` (Decision 8).
*   **Outside-Change Check**: Every save first compares the file's modification date, size, and SHA-256 with the values recorded at load and refuses on mismatch.
*   **Snapshot Backups**: At most 10 timestamped backups in `~/Library/Application Support/Latchkee/Backups/` (inside the sandbox container).

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Phases run in order; each ends with its tests passing.
*   **Phase 1 (read-only)**: header, KDF, decryption, gzip, inner header, XML node tree, model views, search, split view, unlock with master password and keyfile.
*   **Phase 2 (platform)**: Touch ID, bookmarks, clipboard service, auto-lock, global hotkey, command bar.
*   **Phase 3 (editing and saving)**: tree edits, History, password generator, KDBX4 writer, both save paths, backups, outside-change check.
*   **Phase 4 (completion and release)**, one pull request per step, in this order:
    *   **4.1 Release gates**: the inner stream key moves into `SecureBytes`; the missing fixtures from item 43; the mutation fuzz harness from item 45; a coverage report in CI; the 5,000-entry memory measurement. Done first because 4.4 changes the attachment pool, and its tests need the attachment fixture and the fuzz harness.
    *   **4.2 Custom fields** (Decision 16).
    *   **4.3 Groups** (Decision 15, CUJ 7).
    *   **4.4 Attachments** (Decisions 13 and 14, CUJ 6).
    *   **4.5 Signed release** (Decision 17). Depends on nothing above; see Open Question 3.

Mechanical choices made here (no owner decision needed): names follow Decision 12; tests use Swift Testing (`import Testing`); app sources live in `App/` because the app is an Xcode target, not an SPM target. KDBX 3.1 files are rejected with the Decision 11 message. Signing follows Decision 10 (Developer ID, notarized).

### Target Files to Create/Modify

#### Project and build

##### 1. `Package.swift` (Create)
*   **Type / Scope**: SPM manifest.
*   **Proposed Changes**: `swift-tools-version: 6.0`, `platforms: [.macOS(.v14)]`. Library targets `CArgon2` (C), `LatchkeeCore` (depends on `CArgon2`; links system `z` via `linkerSettings: [.linkedLibrary("z")]`), `LatchkeeModel` (depends on `LatchkeeCore`), `LatchkeeSecurity` (depends on `LatchkeeCore`), `LatchkeeSearch` (depends on `LatchkeeModel`). Test targets `LatchkeeCoreTests`, `LatchkeeModelTests`, `LatchkeeSecurityTests`, `LatchkeeSearchTests` with `resources: [.copy("Fixtures")]` where fixtures are used. Swift settings: strict concurrency complete, warnings as errors.

##### 2. `Latchkee.xcodeproj` (Create)
*   **Type / Scope**: Xcode project with one macOS app target `Latchkee`.
*   **Proposed Changes**: Adds the local package and links its four Swift libraries. Deployment target macOS 14.0. Hardened Runtime on. Signing team set; `CODE_SIGN_ENTITLEMENTS = App/Latchkee.entitlements`. A provisioning profile is required because `keychain-access-groups` is used.

##### 3. `App/Latchkee.entitlements` (Create)
*   **Type / Scope**: Entitlements.
*   **Proposed Changes**: `com.apple.security.app-sandbox = true`, `com.apple.security.files.user-selected.read-write = true`, `com.apple.security.files.bookmarks.app-scope = true`, `keychain-access-groups = [$(AppIdentifierPrefix)<bundle id>]`. No network entitlements (Non-Goal 4).

##### 4. `App/Info.plist` (Create)
*   **Type / Scope**: App metadata.
*   **Proposed Changes**: Bundle identifier, `LSMinimumSystemVersion = 14.0`, and the document type for `.kdbx` (UTI `org.keepass.kdbx`, role Editor). macOS needs no usage-description key for Touch ID; the prompt reason is passed at runtime.

##### 5. `.gitignore` (Create)
*   **Type / Scope**: VCS config.
*   **Proposed Changes**: Ignore `.build/`, `.swiftpm/`, `DerivedData/`, `xcuserdata/`, `.DS_Store`, `*.kdbx.tmp-*`. Test fixtures under `Tests/**/Fixtures/` are committed.

##### 6. `README.md` (Create)
*   **Type / Scope**: Developer docs.
*   **Proposed Changes**: Build and test commands, module map, security model summary (what is and is not wiped from memory), how fixtures were generated, and the two save paths.

#### `CArgon2` (`Sources/CArgon2/`)

##### 7. `Sources/CArgon2/include/argon2.h` and `Sources/CArgon2/include/module.modulemap` (Create)
*   **Type / Scope**: Vendored C header and module map.
*   **Proposed Changes**: Exposes `argon2_ctx`, `argon2_context`, the `Argon2_d` / `Argon2_id` type constants, and `argon2_error_message`. The `*_hash_raw` helpers are not used because they fix the Argon2 version at 0x13. Header copied unchanged from the pinned upstream release (`phc-winner-argon2` 20190702); the version is recorded in `Sources/CArgon2/VERSION`.

##### 8. `Sources/CArgon2/argon2.c`, `core.c`, `ref.c`, `encoding.c`, `thread.c`, `blake2/blake2b.c` (+ internal headers), `VERSION` (Create)
*   **Type / Scope**: Vendored C sources.
*   **Proposed Changes**: Reference (portable) implementation only; `opt.c` is excluded so the same code builds on ARM64 and x86_64. `thread.c` provides pthread lanes for the database's parallelism setting.

#### `LatchkeeCore` (`Sources/LatchkeeCore/`)

##### 9. `SecureBytes.swift` (Create)
*   **Type / Scope**: Memory primitive.
*   **Proposed Changes**: `final class SecureBytes: @unchecked Sendable` backed by a slice of a shared `SecureArena`. API: `init(count:)`, `init(copying: some Collection<UInt8>)`, `withUnsafeBytes`, `withUnsafeMutableBytes`, `wipe()`. `deinit` calls `memset_s` and returns its slice to the arena. No `description`, no `Codable`. `@unchecked Sendable` is sound only because each instance is immutable after creation except through `wipe()`, and all arena bookkeeping is locked (item 10).

##### 10. `SecureArena.swift` (Create)
*   **Type / Scope**: Locked memory allocator.
*   **Proposed Changes**: Allocates 64 KB page-aligned slabs with `mmap`, calls `mlock` once per slab (best effort: on `ENOMEM`/`EPERM` the slab stays unlocked and a flag is logged once), hands out slices with a free list, and wipes freed slices. The slab table and free list are guarded by one `OSAllocatedUnfairLock`, because allocation and release happen on the key-derivation task, `VaultActor`, and the main actor. `wipeAll()` takes the same lock and is called on lock.

##### 11. `KDBXError.swift` (Create)
*   **Type / Scope**: Error types.
*   **Proposed Changes**: `enum KDBXError: Error` with user-facing cases: `wrongCredentials`, `unsupportedVersion(major:minor:)` (message text from Decision 11), `legacyKDB`, `unsupportedCipher(uuid:)` with a Twofish-specific message, `unsupportedKDF(uuid:)`, `corruptHeader`, `blockHMACMismatch(index:)`, `gzipCRCMismatch`, `malformedXML(line:)`.

##### 12. `KDBX4Header.swift` (Create)
*   **Type / Scope**: Outer header parser and writer.
*   **Proposed Changes**: Reads signatures `0x9AA2D903` / `0xB54BFB67`, version, then TLV fields (cipher UUID, compression flag, master seed, encryption IV, KDF parameters as a VariantDictionary, public custom data). Checks the version before anything else and throws `unsupportedVersion` / `legacyKDB`. Verifies header SHA-256 and HMAC-SHA256. Phase 3 adds `serialize()` that writes the same fields with new seed and IV and keeps unknown TLV fields and public custom data unchanged.

##### 13. `VariantDictionary.swift` (Create)
*   **Type / Scope**: KDBX4 KDF parameter encoding.
*   **Proposed Changes**: Parses and writes the KDBX4 VariantDictionary format (version 0x0100, typed entries), preserving unknown keys for round-trip.

##### 14. `KeyDerivation.swift` (Create)
*   **Type / Scope**: Master key and HMAC key derivation.
*   **Proposed Changes**: Encryption key = SHA-256(master seed ‖ transformed key). HMAC base key = SHA-512(master seed ‖ transformed key ‖ 0x01). Per-block HMAC key = SHA-512(UInt64 block index LE ‖ HMAC base key). Header HMAC uses block index `UInt64.max`. All outputs are `SecureBytes`.

##### 15. `CompositeKey.swift` (Create)
*   **Type / Scope**: Credential composition.
*   **Proposed Changes**: Password: SHA-256 of UTF-8 bytes. Keyfile: XML v2.0 (`<Data Hash=…>` hex, verifying the 4-byte hash), XML v1.0 (base64 `<Data>`), exactly 32 bytes (raw), exactly 64 hex characters (decoded), anything else (SHA-256 of the file). Composite = SHA-256(concatenation of component hashes). The password component is optional and modelled as `password: SecureBytes?`: `nil` means no password component (keyfile-only databases); an empty value means the component is SHA-256 of the empty string, as KeePass 2.x does when the password box is ticked but left empty. These open different databases, so the unlock screen must not convert one into the other.

##### 16. `Argon2KDF.swift` and `AESKDF.swift` (Create)
*   **Type / Scope**: Key derivation.
*   **Proposed Changes**: `func derive(composite: SecureBytes, parameters: KDFParameters) async throws -> SecureBytes` run via `Task.detached(priority: .userInitiated)`. Argon2 reads salt, iterations, memory (bytes → KiB), parallelism, and version (0x10 or 0x13; anything else throws `unsupportedKDF`) from the VariantDictionary and calls `argon2_ctx` with that version. libargon2 wipes its working memory before freeing it by default (`FLAG_clear_internal_memory = 1` in `core.c`); the vendored copy must keep that default. AES-KDF runs `rounds` iterations of AES-256-ECB over both 16-byte halves with `CCCrypt(kCCOptionECBMode)`, then SHA-256.

##### 17. `KDBX4BlockStream.swift` (Create)
*   **Type / Scope**: HMAC block reader and writer.
*   **Proposed Changes**: Reader: for each block read 32-byte HMAC, 4-byte length, data; verify HMAC-SHA256(block index ‖ length ‖ data) before returning data; a zero-length block ends the stream. Writer (Phase 3): 1 MiB blocks plus a terminating empty block.

##### 18. `CipherEngine.swift` (Create)
*   **Type / Scope**: Payload ciphers.
*   **Proposed Changes**: AES-256-CBC with PKCS#7 via `CCCrypt` (decrypt and encrypt). ChaCha20 (RFC 7539, 96-bit nonce, counter starting at 0) in Swift. Selected by cipher UUID; Twofish UUID throws `unsupportedCipher`.

##### 19. `StreamCiphers.swift` (Create)
*   **Type / Scope**: Inner protected-value stream.
*   **Proposed Changes**: Stateful keystream generator. ID 3: ChaCha20 with key = SHA-512(inner key)[0..<32], nonce = [32..<44]. ID 2: Salsa20 with key = SHA-256(inner key) and the fixed KeePass nonce. `func xor(_ bytes: inout SecureBytes)` consumes keystream in call order.

##### 20. `ZlibCodec.swift` (Create)
*   **Type / Scope**: Gzip.
*   **Proposed Changes**: `inflateInit2(windowBits: 15 + 16)` to decode gzip with header and CRC32 check; `deflateInit2(…, 15 + 16, …)` for Phase 3 writing. Rejects output beyond 512 MB to stop decompression bombs.

##### 21. `InnerHeader.swift` (Create)
*   **Type / Scope**: Inner header parser and writer.
*   **Proposed Changes**: TLV fields 0x01 stream ID, 0x02 stream key (into `SecureBytes`), 0x03 binary (first byte = protection flag, rest = data; stored in order as the attachment pool), 0x00 end. Writer emits a new stream key and the same binaries in the same order.

##### 22. `XMLNode.swift` (Create)
*   **Type / Scope**: XML node tree (Decision 6).
*   **Proposed Changes**: `struct XMLNode: Sendable` with `name`, `attributes: [(String, String)]` (ordered), `children: [XMLNode]`, `content: Content` where `enum Content { case none, text(String), protected(SecureBytes) }`. Helpers for path lookup (`Meta/HistoryMaxItems`, `Root/Group`).

##### 23. `KDBX4XMLParser.swift` (Create)
*   **Type / Scope**: XML to node tree.
*   **Proposed Changes**: `XMLParserDelegate` with `shouldResolveExternalEntities = false` that builds `XMLNode`s. For an element with `Protected="True"`, base64-decodes the text, XORs it with the inner stream (document order), and stores `.protected(SecureBytes)`; the decoded base64 string is not kept. Rejects documents deeper than 256 levels.

##### 24. `XMLTreeWriter.swift` (Create, Phase 3)
*   **Type / Scope**: Node tree to XML.
*   **Proposed Changes**: Writes UTF-8 XML with `<?xml version="1.0" encoding="utf-8" standalone="yes"?>`, original element and attribute order, escaping `& < > " '` and writing control characters that XML 1.0 forbids as an error rather than emitting invalid XML. Protected values are XORed with the new inner stream in document order and base64-encoded at write time; the plaintext never becomes a `String`.

##### 25. `KDBX4Reader.swift` (Create)
*   **Type / Scope**: Read pipeline.
*   **Proposed Changes**: `static func open(data: Data, key: CompositeKey) async throws -> (header: KDBX4Header, inner: InnerHeader, tree: XMLNode)` chaining items 12–23 in the order of the Cryptographic Pipeline. Decompression runs only when the header compression flag is 1 (gzip); 0 means the decrypted payload is used as is; any other value throws `corruptHeader`. `KDBX4Writer` keeps the flag the database was opened with.

##### 26. `KDBX4Writer.swift` (Create, Phase 3)
*   **Type / Scope**: Write pipeline.
*   **Proposed Changes**: `static func serialize(header:inner:tree:key:) async throws -> Data`: new master seed, IV, and inner stream key from `SecRandomCopyBytes`; header with HMAC; `XMLTreeWriter`; gzip; encrypt; HMAC blocks.

##### 27. `PasswordGenerator.swift` (Create, Phase 3)
*   **Type / Scope**: Password generator.
*   **Proposed Changes**: Length 8–128 (default 20); character sets lower, upper, digits, symbols, with an option to exclude look-alike characters; uses `SecRandomCopyBytes` with rejection sampling to avoid bias; returns `SecureBytes`.

#### `LatchkeeModel` (`Sources/LatchkeeModel/`)

##### 28. `Vault.swift`, `Group.swift`, `Entry.swift` (Create)
*   **Type / Scope**: Read-only views over `XMLNode`.
*   **Proposed Changes**: Each view holds a path into the tree and exposes typed accessors (`uuid`, `title`, `username`, `url`, `notes`, `tags`, `times`, `customFields`, `attachments`, `password -> SecureBytes?`). No stored copies of field values.

##### 29. `TreeEditor.swift` (Create, Phase 3)
*   **Type / Scope**: Edits.
*   **Proposed Changes**: `setField`, `addEntry`, `deleteEntry` (moves to Recycle Bin group if enabled, otherwise adds a `DeletedObjects` record), `moveEntry` (sets `PreviousParentGroup` for KDBX 4.1). Before any entry edit: copy the entry node without its `History` into `History`, set `Times/LastModificationTime`, trim by `HistoryMaxItems` and `HistoryMaxSize`. Phase 3 does not add, remove, or replace attachments: binary references (`<Binary><Value Ref="n"/>`) in the XML index into the inner-header attachment pool, and the writer emits that pool unchanged, so the indexes stay valid. Attachment editing is a later change that must rebuild the pool and renumber references together.

##### 30. `EntryReference.swift` (Create)
*   **Type / Scope**: Display and search projection.
*   **Proposed Changes**: `struct EntryReference: Sendable, Identifiable` with uuid, title, username, url, tags, group path. Built from the tree after unlock; dropped on lock.

#### `LatchkeeSecurity` (`Sources/LatchkeeSecurity/`)

##### 31. `KeychainManager.swift` (Create)
*   **Type / Scope**: Keychain storage.
*   **Proposed Changes**: `store(composite:for databaseID:)`, `load(for:reason:) async throws -> SecureBytes`, `remove(for:)`. Item: `kSecClassGenericPassword`, `kSecUseDataProtectionKeychain = true`, access control `.biometryCurrentSet` with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`. `databaseID` is a random `UUID` the app assigns when a database is first opened and stores in `UserDefaults` next to its bookmark. It never changes, so re-creating the bookmark after a save (Decision 5) or changing the file's contents does not orphan the Keychain item. KDBX4 has no database identifier in its unencrypted header, so one cannot be derived from the file before unlock.

##### 32. `BiometricService.swift` (Create)
*   **Type / Scope**: Touch ID availability and errors.
*   **Proposed Changes**: `isAvailable` via `canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics)`; maps `LAError` (`userCancel`, `biometryLockout`, `biometryNotEnrolled`, item-not-found after enrollment change) to `UnlockFallback` reasons. Shows no prompts.

##### 33. `PasteboardService.swift` (Create)
*   **Type / Scope**: Clipboard.
*   **Proposed Changes**: `copySecret(_:)`: `prepareForNewContents(with: .currentHostOnly)`, write string plus `org.nspasteboard.ConcealedType` and `org.nspasteboard.AutoGeneratedType`, record `changeCount`, schedule clear after 30 s if unchanged. `copyPlain(_:)` for usernames (no concealment). `clearIfOurs()` on lock and termination.

##### 34. `HotKeyService.swift` (Create, Phase 2)
*   **Type / Scope**: Global hotkey.
*   **Proposed Changes**: Carbon `RegisterEventHotKey` with an `EventHandlerUPP`; default `⌥⌘P`, user-configurable; unregisters on deinit.

##### 35. `BookmarkManager.swift` (Create)
*   **Type / Scope**: Sandbox file access.
*   **Proposed Changes**: Stores bookmarks in `UserDefaults` keyed by database ID: file bookmark for local/cloud volumes, folder bookmark for network volumes (`volumeIsLocalKey == false`). `resolve()` returns a scoped URL handle that calls `stopAccessingSecurityScopedResource` on release; re-creates on `bookmarkDataIsStale` and after each save; reports `volumeUnavailable` when the volume is not mounted.

##### 36. `AutoLockService.swift` (Create, Phase 2)
*   **Type / Scope**: Idle and sleep lock.
*   **Proposed Changes**: Locks on `NSWorkspace.willSleepNotification`, `screensDidSleepNotification`, `sessionDidResignActiveNotification`, and when `CGEventSource.secondsSinceLastEventType(.combinedSessionState, .any)` exceeds the timeout (checked every 15 s). Timeout 1–60 minutes, default 5; values above 60 are not offered.

#### `LatchkeeSearch` (`Sources/LatchkeeSearch/`)

##### 37. `SearchIndex.swift` and `FuzzyMatcher.swift` (Create)
*   **Type / Scope**: Search.
*   **Proposed Changes**: `actor SearchIndex` built from `[EntryReference]` plus notes text; lowercased, diacritic-folded tokens; prefix matches score above subsequence matches; title > URL host > username > tags > notes. `clear()` on lock. Passwords are never passed in.

#### App (`App/`)

##### 38. `App/LatchkeeApp.swift` (Create)
*   **Type / Scope**: Entry point.
*   **Proposed Changes**: `@main` SwiftUI `App` with a single `Window` scene (not `DocumentGroup`), `Settings` scene, and menu commands (Lock `⌘L`, Copy Username `⌘B`, Copy Password `⇧⌘C`, Inspector `⌘I`).

##### 39. `App/ViewModels/VaultViewModel.swift` (Create)
*   **Type / Scope**: State.
*   **Proposed Changes**: `@MainActor @Observable` with states `locked`, `deriving(progress)`, `unlocked`, `volumeUnavailable`, `conflict`. Owns the unlock flow (Keychain first if enrolled, else password), search text, selection, and lock (calls wipe on arena, index, references, pasteboard).

##### 40. `App/Views/UnlockView.swift`, `VaultSplitView.swift`, `EntryDetailView.swift`, `SettingsView.swift` (Create); `CommandBarView.swift` (Create, Phase 2); `ConflictSheet.swift` (Create, Phase 3)
*   **Type / Scope**: SwiftUI views.
*   **Proposed Changes**: Unlock (password field with a "No password" option for keyfile-only databases, keyfile picker, Touch ID toggle only if available, Cancel during derivation); 3-pane split view with search field focused on unlock, `Space` types into search; detail with masked password and Reveal that materializes a `String` only while shown; settings (timeout, hotkey, Touch ID removal); command bar in an `NSPanel`; conflict sheet with "Reload from disk" and "Save as copy".

##### 41. `App/Services/PersistenceService.swift` (Create, Phase 3)
*   **Type / Scope**: Saving.
*   **Proposed Changes**: Implements the 9 Write Safety steps. Chooses the path by `volumeIsLocalKey`: Decision 5 (item-replacement folder, volume check, `replaceItemAt` in a coordinated write) or Decision 8 (temp file in granted folder, `fsync`, `rename(2)`, without `NSFileCoordinator`). Writes backups and keeps 10.

##### 42. `App/Services/FileChangeMonitor.swift` (Create)
*   **Type / Scope**: Outside-change detection.
*   **Proposed Changes**: Records date, size, SHA-256 at load. Local/cloud: `NSFilePresenter` callback triggers a re-check. All volumes: re-check on `NSApplication.didBecomeActiveNotification` and before save. Publishes `changedExternally` to the view model.

#### Tests (`Tests/`)

##### 43. `Tests/LatchkeeCoreTests/Fixtures/` (Create)
*   **Type / Scope**: Test databases.
*   **Proposed Changes**: Hand-made in each client with password `test` and documented in `Fixtures/README.md`: KeePassXC (Argon2d + AES, Argon2id + ChaCha20, AES-KDF, attachments, custom icons, History), KeePass 2.x (AES-KDF + AES), Strongbox (Argon2id), KeePassium (Argon2id + ChaCha20), KDBX 3.1 file, Twofish file, `.kdb` file; four keyfiles (XML v2, 32-byte, 64-hex, arbitrary).

##### 44. `Tests/LatchkeeCoreTests/` (Create)
*   **Type / Scope**: Unit tests.
*   **Proposed Changes**: `HeaderTests`, `KeyDerivationTests` (Argon2 RFC 9106 vectors, AES-KDF vector), `CipherTests` (RFC 7539 ChaCha20, Salsa20 vectors, AES-CBC), `ZlibCodecTests` (valid, bad CRC, bomb limit), `InnerHeaderTests`, `CompositeKeyTests` (all four keyfile kinds), `ReaderFixtureTests` (every fixture opens or throws the expected `KDBXError`), `SecureArenaTests` (wipe on free, behaviour when `mlock` fails), `RoundTripTests` (Phase 3: open → save unchanged → re-open → node trees equal), `XMLTreeWriterTests` (escaping, attribute order, control characters).

##### 45. `Tests/LatchkeeCoreTests/MutationFuzzTests.swift` (Create)
*   **Type / Scope**: Fuzz-style tests.
*   **Proposed Changes**: libFuzzer is not available in Xcode's toolchain and `LatchkeeCore` uses CommonCrypto, so it cannot be fuzzed on Linux. Instead, a seeded mutation harness: for each fixture, 10,000 iterations of bit flips, truncations, and length-field changes fed to `KDBX4Header`, `KDBX4BlockStream`, `InnerHeader`, `ZlibCodec`, and `KDBX4XMLParser`; pass = no crash, only `KDBXError`. Random XML trees written by `XMLTreeWriter` must re-parse to the same tree. Iterations raised to 1,000,000 in a nightly scheme.

##### 46. `Tests/LatchkeeModelTests/TreeEditorTests.swift`, `Tests/LatchkeeSecurityTests/PasteboardServiceTests.swift`, `Tests/LatchkeeSearchTests/SearchIndexTests.swift` (Create)
*   **Type / Scope**: Unit tests.
*   **Proposed Changes**: History copy and trimming, `DeletedObjects`, `PreviousParentGroup`; pasteboard types, `changeCount` rule, clear on lock; search ranking and the 5 ms / 5,000-entry benchmark.

#### Phase 4

##### 47. `Sources/LatchkeeCore/InnerHeader.swift`, `KDBX4Reader.swift`, `KDBX4Writer.swift` (Modify, 4.1 and 4.4)
*   **Type / Scope**: Key handling and attachment pool.
*   **Proposed Changes**: 4.1: `streamKey` becomes `SecureBytes`, as item 21 intended (it is still `[UInt8]`). 4.4: `KDBX4Document.innerHeader` becomes mutable; `InnerHeader.addBinary(_:flags:) -> Int` reuses an item with the same SHA-256; `KDBX4Writer` runs the Decision 13 compaction when the document is marked as having attachment changes, and otherwise writes the pool unchanged.

##### 48. `Tests/LatchkeeCoreTests/Fixtures/` (Modify, 4.1)
*   **Type / Scope**: Test databases.
*   **Proposed Changes**: Add what item 43 lists but is still missing. Only `kxc-argon2d-aes.kdbx` and the KDBX 3.1 file exist today. Fixtures made with `keepassxc-cli`: Argon2id + ChaCha20, AES-KDF, and one database with attachments (including one shared by two entries and one referenced only from History), custom icons, custom fields, and History. The owner makes the files from KeePass 2.x, Strongbox, and KeePassium, plus the Twofish and `.kdb` files, because those need the other apps. Each file goes in `Fixtures/README.md`.

##### 49. `Tests/LatchkeeCoreTests/MutationFuzzTests.swift` and `.github/workflows/ci.yml` (Create / Modify, 4.1)
*   **Type / Scope**: Fuzzing and coverage.
*   **Proposed Changes**: The item 45 harness, run with 10,000 iterations on every pull request. A scheduled nightly CI workflow runs 1,000,000 iterations, chosen with an environment variable, because SwiftPM has no separate fuzz scheme. CI runs `swift test --enable-code-coverage` and fails below 85% line coverage for `LatchkeeCore` and `LatchkeeSecurity`. Memory: `MemoryFootprintTests` (opt-in, `LATCHKEE_MEMORY_TEST=1`) unlocks a generated 5,000-entry database and reads `phys_footprint` from `task_info`. The result is recorded in this document, and over 50 MB fails the test.

##### 50. `Sources/LatchkeeModel/TreeEditor.swift` and `Entry.swift` (Modify, 4.2–4.4)
*   **Type / Scope**: Edits.
*   **Proposed Changes**: 4.2: `EntryChanges.setCustomField(_:value:protected:)`, `renameCustomField`, `removeCustomField`, with the Decision 16 name rules (throws `TreeEditError.invalidFieldName`). 4.3: `addGroup(to:name:) -> UUID`, `updateGroup`, `moveGroup(_:to:)` (throws `TreeEditError.invalidMove`), `deleteGroup`, `emptyRecycleBin()`. 4.4: `addAttachment(name:data:to:)` and `removeAttachment(name:from:)` as `EntryChanges` (attachment names must be unique within the entry), and `Entry.attachmentData(name:) -> [UInt8]?` for Export.

##### 51. `App/Views/EntryEditorView.swift` (Modify, 4.2 and 4.4)
*   **Type / Scope**: UI.
*   **Proposed Changes**: Fields section, with a row per field, a protected toggle, and Add Field. Attachments section, with name, size, Add File…, Remove, Export…, a drop target, and the over-10 MB warning. `EntryForm` keeps attachment changes as a list of pending adds and removes. Bytes go into the document only on Done.

##### 52. `App/Views/VaultSplitView.swift`, `App/Views/GroupEditorView.swift` (Modify / Create, 4.3)
*   **Type / Scope**: UI.
*   **Proposed Changes**: Sidebar context menu: New Group, Rename, Edit Group…, Delete, and Empty Recycle Bin on the bin. Entries and groups can be dragged onto sidebar groups. The menu bar gets New Group (`⇧⌘N`). The group sheet edits the name, notes, and icon.

##### 53. `App/VaultModel.swift` (Modify, 4.2–4.4)
*   **Type / Scope**: App state.
*   **Proposed Changes**: Group commands that go through `apply` and mark the database as edited. Export uses `NSSavePanel` and writes with `Data.write(to:options: .atomic)`.

##### 54. `project.yml`, `scripts/release.sh`, `scripts/ExportOptions.plist`, `README.md` (Modify / Create, 4.5)
*   **Type / Scope**: Distribution.
*   **Proposed Changes**: The Release configuration as in Decision 17. A README with the tagline from Decision 12, how to build, and how to release. `release.sh` exits early if the working tree is not clean or the tag is missing, then prints `spctl -a -vvv -t install` output for the stapled DMG.

##### 55. `Tests/LatchkeeModelTests/` and `Tests/LatchkeeCoreTests/AttachmentPoolTests.swift` (Modify / Create, 4.2–4.4)
*   **Type / Scope**: Unit tests.
*   **Proposed Changes**:
    *   Field name rules.
    *   Group moves that must be refused, and `DeletedObjects` for a deleted subtree.
    *   Pool compaction:
        *   duplicate content merges;
        *   an item referenced only from History survives;
        *   unreferenced items are dropped only after an attachment edit;
        *   an unchanged document writes a byte-identical pool.
    *   An opt-in KeePassXC interop test (`LATCHKEE_INTEROP_DIR`) that adds an attachment and checks `keepassxc-cli attachment-export` returns the same bytes.

### Verification Plan

*   **Compilation/Build**: `swift build -c release` and `xcodebuild -scheme Latchkee -configuration Release build` with strict concurrency and warnings as errors.
*   **Unit Tests**: `swift test --parallel`; nightly `xcodebuild test -scheme LatchkeeFuzz` for the 1,000,000-iteration run.
*   **Static Analysis & Linting**: `swift-format lint --recursive Sources App Tests`; Xcode Analyze on the app target.
*   **Test Coverage Requirement**: ≥ 85% line coverage for `LatchkeeCore` and `LatchkeeSecurity`, reported by `swift test --enable-code-coverage`.
*   **Manual / Integration (each phase gate)**:
    1. Open every fixture; unsupported ones show the expected message.
    2. Unlock with password + each keyfile kind; Cancel during a slow Argon2 run returns to the unlock screen.
    3. Enroll Touch ID, relaunch, unlock with one prompt; add a fingerprint in System Settings and confirm fallback to the master password.
    4. Copy a password: Maccy/Raycast do not record it, a second Mac signed into the same Apple ID does not receive it, it clears after 30 s, and copying something else first prevents the clear.
    5. Auto-lock after the timeout and on sleep; after lock, the inspector, search results, and clipboard are empty.
    6. Save on each storage type: local APFS folder, OneDrive folder under `~/Library/CloudStorage`, and the owner's NFS mount. For each: the save succeeds, the bookmark still resolves after relaunch, a backup appears, and killing the app during the write (via a debug delay) leaves the old file intact.
    7. Change the file from another machine (NFS) and from OneDrive's web UI; the app shows the conflict sheet on activation and refuses to save over it.
    8. Phase 3 round-trip: save each fixture unchanged and open it in KeePassXC and KeePass 2.x; no data is missing.
    9. Phase 4 fields and attachments: add a protected custom field and a PDF attachment, then save. In KeePassXC, the field is protected and the PDF is byte-identical. Remove the attachment and save again; KeePassXC still shows it in the previous version.
    10. Export an attachment, then list the app container's `tmp` and `Caches` folders: no copy of the file is there.
    11. Groups: create nested groups, move entries and groups, delete a group, and empty the bin. KeePassXC shows the same tree, and the deleted items are not brought back by a KeePassXC merge with an older copy.
    12. Release: `spctl -a -vvv -t install Latchkee.dmg` reports "Notarized Developer ID". In a fresh macOS user account, the app opens with no Gatekeeper warning, and Touch ID enrollment works in that build.

--------------------------------------------------------------------------------

*Drafted with EGM*
