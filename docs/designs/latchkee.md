# Latchkee: Native macOS KDBX4 Client

*   **Author:** EGM Draft
*   **Status:** Proposed
*   **Date:** 2026-11-19 (Phase 4 added 2026-11-20, revised after review 2026-11-21)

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
*   **Goal 8:** Saving an unchanged database loses no data: every element written by another KeePass client, including History, CustomData, attachments, and custom icons, is written back. From Phase 4 step 4, the attachment pool may be renumbered and compacted on save (Decision 13), so round-trip tests compare the bytes each `<Binary>` reference resolves to, not the raw pool.
*   **Goal 9 (Release gates, Phase 4):** The inner stream key is held in `SecureBytes`. The KeePassXC fixtures in item 48 exist and pass round-trip tests. The mutation harness (item 49) runs on every pull request without a crash. CI fails when line coverage of `LatchkeeCore` or `LatchkeeSecurity` drops below the gate in item 56. The app's memory with a 5,000-entry database unlocked is measured with `footprint` (item 57), recorded under Performance & Latency, and is under 80 MB (revised from 50 MB on 2026-11-21, Question 8).
*   **Goal 10 (Custom fields, Phase 4):** The user can add, rename, change, remove, and protect custom fields on an entry. After a save, the KeePassXC app shows the same fields, and the protected ones as protected.
*   **Goal 11 (Groups, Phase 4):** The user can create, rename, edit, move, and delete groups, drag entries and groups onto groups, and empty the Recycle Bin. After a save, the KeePassXC app shows the same tree, and `keepassxc-cli merge` of an older copy into the saved file does not bring back any deleted group or entry.
*   **Goal 12 (Attachments, Phase 4):** The user can add a file to an entry, remove it, and export it. `keepassxc-cli attachment-export` returns an added file byte-identical. A save never drops an attachment that an entry or one of its History versions refers to. Decrypted attachment bytes reach disk only in the file the user named in a save panel: after an Export, no new file in the app container's `tmp` or `Library/Caches`, or next to the chosen file, contains them.
*   **Goal 13 (Signed release, Phase 4):** `scripts/release.sh` on a tagged commit produces a disk image for which `spctl -a -t open --context context:primary-signature -v` prints `accepted` and `source=Notarized Developer ID`. The app opens in a fresh macOS user account without a Gatekeeper warning, and Touch ID enrollment and unlock work in that build.

## Non-Goals

*   **Non-Goal 1:** Browser extension integration, local WebSocket servers, or IPC sockets (e.g., KeePassXC-browser or KeePassHTTP protocols).
*   **Non-Goal 2:** KeePass 1.x (`.kdb`) files and the Twofish cipher (offered by KeePassXC for KDBX4). The app reads the file header, recognizes these cases, and tells the user what the file uses and how to convert it, instead of failing with a generic error.
*   **Non-Goal 3:** Three-way merge algorithms or custom cloud synchronization conflict resolvers.
*   **Non-Goal 4:** Remote network calls, background update daemons, or telemetry collection.
*   **Non-Goal 5 (Phase 4):** Editing custom icons, AutoType settings, entry expiry, or `CustomData`. They are written back unchanged, as in Phase 3.
*   **Non-Goal 6 (Phase 4):** Opening or previewing an attachment with Quick Look, "Open With", or drag-out. Each writes a decrypted copy to a folder the user cannot see or clean up. The in-app text view of small text attachments (Decision 14) writes no file and is not covered by this non-goal.
*   **Non-Goal 7 (Phase 4):** Merging two versions of a database (Non-Goal 3 still applies). Phase 4 only writes the records other clients need to merge correctly: `DeletedObjects`, `LocationChanged`, and `PreviousParentGroup`.
*   **Non-Goal 8 (Phase 4):** Automatic updates or an update check (Non-Goal 4). New versions are downloaded by hand.
*   **Non-Goal 9 (Phase 4):** Signing or notarizing in CI. Signing identities and notary credentials stay on the owner's Mac.
*   **Non-Goal 10 (Phase 4):** A public launch: website, license choice, and the Decision 12 name check (Open Question 1).
*   **Non-Goal 11 (Phase 4):** Purging a removed attachment from History or backups. Removing an attachment removes it from the current entry only. History versions keep it until History is trimmed, and the local backups keep it until they rotate out (CUJ 8).

## Known Limits (Phase 4)

Accepted gaps. Each is stated so that nobody assumes otherwise.

*   The inline text of an attachment (Decision 14) is an ordinary `String` while its entry is selected, including for protected attachments. It is released when the entry is deselected but cannot be wiped.
*   Export makes one `Data` copy of the attachment. It is released after the write but cannot be wiped.
*   Opening and saving leave temporary plaintext copies that are released but not wiped. On open: slices made by `InnerHeader(parsing:)` for unprotected items, and zlib's growing output buffer. On save: the arrays `InnerHeader.serialize()` builds while growing its output, the old buffer left when `payload += xml` reallocates, and zlib's growing deflate buffer. This applies to protected attachments too. Memory protection stays best effort (Security & Privacy).
*   An attachment that another client saved without the protection flag is held in ordinary memory and is not wiped on lock (Question 4).
*   A removed attachment stays in History and in backups (Non-Goal 11).
*   Fixtures from KeePass 2.x, Strongbox, and KeePassium may never be made (Question 6). Round-trip fidelity for those clients stays untested until they are.
*   An Export interrupted by a crash can leave a partial file at the location the user chose, because Export does not use `.atomic` (Decision 14).
*   While the entry editor is open, custom field values, protected ones included, are ordinary `String`s in the form, as the password already is. They are released when the sheet closes but cannot be wiped.

## Open Questions

Phases 1–3 have none open. Phase 4 (steps are numbered 1–5; see Detailed Implementation Plan):

*   **Question 1 (Audience for the first signed build), answered by Non-Goal 10:** the step 5 build is for the owner only. Going public (name check, license, a README for strangers, hosting) is a separate decision.
*   **Question 2 (Large attachments), answered 2026-11-21:** a file of 10 MiB or more shows a warning (Decision 14). There is no limit when adding; the save refuses a database it could not reopen.
*   **Question 3 (Order), open; the plan uses the proposal:** Step 5 (signed release) depends on nothing else in Phase 4. Proposed: keep the order 1 → 5. Moving step 5 first would let the owner use a notarized build while steps 1–4 are built.
*   **Question 4 (Which attachments are wiped on lock), answered (A), 2026-11-20:** Pool items with the protection flag (bit 0 of the inner-header flags byte) are held in `SecureBytes` and wiped on lock. Items without it stay in ordinary memory and are released on lock, as today. Re-asked after correcting a false premise: `SecureBytes` does not `mlock` memory, so holding every attachment in it would cost about the same memory as `[UInt8]` (Alternative 15). The owner kept (A).
    *   **4a, answered (shown inline):** An attachment of at most 64 KiB that decodes as UTF-8 is shown as text in the entry details, from memory, with no file written. This includes protected attachments and PEM files such as `.crt` and `.key`; the resulting `String` is a Known Limit.
    *   **4b, answered (always protect added files):** Every file the user adds gets the protection flag, so it is held in `SecureBytes` and wiped on lock. The editor has no switch for it.
*   **Question 5 (When to compact the attachment pool), answered (A), 2026-11-20:** On every save, as KeePass 2.x and KeePassXC do (Decision 13). Rejected: only after an attachment edit (Alternative 13), and never (Alternative 14).
*   **Question 6 (Fixtures only the owner can make), open; the plan uses the proposal:** Files from KeePass 2.x, Strongbox, and KeePassium need those apps. Proposed: they do not block step 1; their README rows stay under "Still needed" until they exist.
*   **Question 7 (Added file with a name already used in the entry), answered 2026-11-21:** rename it with " (2)", " (3)", and so on, before the extension (Decision 14).
*   **Question 8 (Memory over 50 MB at step 1), answered 2026-11-21:** it blocks step 2 until the cause is found and fixed (item 57). **Follow-up, answered 2026-11-21:** the first measurement was 113 MB. After the fixes in item 57 it was 77 MB, of which the locked app itself is 29 MB and SwiftUI's list of 5,000 rows about 10 MB. The remaining known cuts would reach about 67 MB, and 50 MB would need a flat node tree (a rewrite of Decision 6). The owner revised the limit to 80 MB at 5,000 entries; step 2 is unblocked. The remaining cuts are an optional follow-up.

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
*   **Decision 6 (XML Node Tree as the Saved Copy):** `Foundation.XMLParser` reports elements as events and builds no tree, so the parser builds a small node tree itself (element name, attributes in original order, children in original order, text). Protected values (`Protected="True"`) are stored in the tree as handles to `SecureBytes`, never as text. This tree is the copy written back on save. From Phase 4 step 1, the reader packs each `History` element's children into one `SecureBytes` buffer (`PackedNodes`) to save memory (item 57); reading `children` unpacks them, and changing them stores a tree again. `Vault`, `Group`, and `Entry` are read-only views over the tree; edits change tree nodes. A matching `XMLTreeWriter` serializes the tree, re-encrypting protected values in document order with the new inner stream key.
*   **Decision 7 (Touch ID Only):** The Keychain item uses the access rule `.biometryCurrentSet` only. Apple Watch and the Mac login password are not accepted, so adding or removing a fingerprint always invalidates quick unlock. Macs without Touch ID use the master password.
*   **Decision 8 (Network Volumes such as NFS):** Decision 5 applies to databases on local disks and cloud folders under `~/Library/CloudStorage` (OneDrive, iCloud Drive, Dropbox). When `URLResourceKey.volumeIsLocalKey` is `false` (NFS, SMB), the app instead asks the user to grant the database's folder through `NSOpenPanel` and stores a folder bookmark. Saving writes a temporary file next to the database (`.<name>.kdbx.tmp-<uuid>`), calls `fsync`, and renames it over the original with `rename(2)`, which the NFS server performs atomically within one directory. `NSFilePresenter` and FSEvents do not see changes made by other machines, so the app records the file's modification date, size, and SHA-256 at load time, re-checks them when the app becomes active, and checks them again immediately before every save; if they differ, the save is refused and the conflict sheet from CUJ 5 is shown. This path deliberately does not use `NSFileCoordinator`: coordination only covers processes on the same Mac, so it adds nothing against other machines and can stall on network mounts; the pre-save check is the protection. Limitation: a second machine can still write between the final check and the rename (a window of milliseconds); the app has no cross-machine lock.
*   **Decision 9 (Edits Stay in Memory Until Save):** Most use is reading. After unlock, all reads come from memory; the original file is not touched again until the user saves. Edits change the in-memory node tree only. There is no autosave and no on-disk working copy; the original is written only when the user chooses Save (`⌘S`), using Decision 5 or Decision 8. Closing, locking, or quitting with unsaved edits shows "Save / Discard / Cancel". Consequence: unsaved edits are lost if the app crashes, and the database cannot be opened while its NFS volume is unmounted.
*   **Decision 10 (Distribution):** Direct download only, signed with Developer ID and notarized; personal use first. The Mac App Store is not targeted. Touch ID storage needs the `keychain-access-groups` entitlement, which needs a provisioning profile; the owner already has an Apple Developer Program membership, so Developer ID signing, notarization, and a Developer ID provisioning profile with `keychain-access-groups` are available from the first build. No fallback build without Touch ID is needed.
*   **Decision 11 (KDBX 3.1 Files):** Rejected with an actionable message; KDBX 3.1 parsing is not planned. Message: "This database uses the older KDBX 3.1 format. Make a backup, then convert it to KDBX 4 in KeePassXC or KeePass 2.x (choose Argon2 as the key derivation function in the database security settings) and open it again. Before converting, check that every other app you use with this database supports KDBX 4." The message names no menu paths, because those change between client versions.
*   **Decision 12 (Name):** The project is named **Latchkee**, avoiding the clash with the existing Objective-C MacPass app and the Apple "Mac" trademark. It does not say "KeePass", so the tagline and README state "KeePass (KDBX 4) client for macOS". Bundle identifier `<reverse-domain>.latchkee`; module prefix `Latchkee`. Before the first public release, check GitHub and the web for existing apps named Latchkee.
*   **Decision 13 (Attachment Pool Compacted on Every Save, Phase 4):** Edits never renumber the inner-header pool. Adding a file always appends a new protected pool item (`InnerHeader.addProtectedBinary`) and writes `<Binary><Key>name</Key><Value Ref="n"/></Binary>` into the entry. It never reuses an existing item with the same content, because that item may lack the protection flag. Removing an attachment removes only the entry's `<Binary>` element; History versions keep their own references. Every save, `KDBX4Writer.serialize` compacts a local copy of the document (see "Phase 4 Changes to the Pipeline") and writes that copy. The save installs the in-memory document, not the compacted copy, as it does today; so the normal save, the recovery copy, and Save as Copy all use the same path, and compacting again gives the same result. A `<Binary>` whose `<Value>` has no `Ref` is left unchanged. This matches KeePass 2.x and KeePassXC (Question 5).
*   **Decision 14 (Attachments in Memory and on Disk, Phase 4):**
    *   **Memory:** Pool items with the protection flag are held in `SecureBytes` and wiped on lock; other items are `[UInt8]`, released on lock (Question 4). Every added file is flagged (Question 4b).
    *   **In:** `NSOpenPanel` or a drop on the editor. The file's size is read with `fstat`, then the file is read with `read(2)` directly into a `SecureBytes` buffer of that size, so no full `Data` copy exists. If the file ends early or has more bytes than `fstat` reported, the add fails with "The file changed while it was being read." An added file whose name is already used in the entry is renamed with " (2)", " (3)", and so on, before the extension (Question 7); the editor form does the renaming before anything reaches `TreeEditor`.
    *   **Size:** a file of 10 MiB or more shows a warning line under its row in the editor (Question 2). There is no limit when adding. The writer refuses to serialize a decompressed payload over 512 MiB (`ZlibCodec.defaultMaxOutput`, the reader's limit for compressed files), so Latchkee never saves a file it cannot reopen; the save then fails with "The database is too large to save (over 512 MiB). Remove large attachments and save again." 
    *   **Out:** only through Export… (`NSSavePanel`), written with `Data.write(to:)` without `.atomic`, so no temporary file appears next to the chosen one. There is no Open, Quick Look, or drag-out (Non-Goal 6).
    *   **Inline text (Question 4a):** an attachment of at most 64 KiB that decodes as UTF-8 is shown in the inspector as monospaced text that cannot be selected, with a Copy button. Copy calls `PasteboardService.copySecret`, so Goal 5 applies: concealed, current Mac only, cleared after 30 seconds; an unprotected item is first copied into `SecureBytes(copying:)`, because `copySecret` takes only `SecureBytes`. An empty attachment shows no text.
*   **Decision 15 (Group Edits, Phase 4):** New Group, rename, notes, and icon edit the group node and set `Times/LastModificationTime`; groups have no History in KDBX. New Group goes into the selected group, or the root when none is selected. Choosing a standard icon removes `CustomIconUUID`. Empty notes remove the `<Notes>` element.
    *   **Moves:** moving a group or entry sets `LocationChanged` (which KeePassXC's `Merger::mergeGroup` uses to pick the parent) and, in KDBX 4.1, `PreviousParentGroup`, placed before `Times` as for entries. Moving an item to its current parent changes nothing. Dropping an item on the Recycle Bin, or on any group inside it, deletes it. "All Entries" in the sidebar stands for the root group.
    *   **Refused:** moving a group into itself or a descendant; moving or deleting the root group or the Recycle Bin (the bin is emptied instead); deleting a group that contains the bin; creating a group inside the bin; emptying the bin when there is none or it is turned off. These throw `TreeEditError.invalidMove` or `.cannotDelete`, and the menus disable them.
    *   **Delete:** moves the group with everything in it to the Recycle Bin. The delete is permanent when the group is already anywhere inside the bin, or when the bin is turned off. A permanent delete, and Empty Recycle Bin for each child of the bin, adds one `DeletedObjects` record for the group and for every group and entry under it, all with one deletion time, as KeePassXC does (`Group::~Group`, `Entry::~Entry`). `Meta/LastSelectedGroup`, `LastTopVisibleGroup`, and `EntryTemplatesGroup` that point to a permanently deleted group are set to the all-zero UUID (and `EntryTemplatesGroupChanged` is updated).
    *   **Rejected alternative:** recording only the deleted group. KeePassXC's `Merger::mergeDeletions` removes a group only when it is empty and was not changed after the deletion time, so its descendants would come back on merge.
*   **Decision 16 (Custom Fields, Phase 4):** The entry editor gains a Fields section: add, rename, change, remove, and mark as protected (`Protected="True"`, stored as `SecureBytes`). The existing `EntryChanges.setField` and `removeField` are reused; only `renameField` is new. Names are trimmed of leading and trailing white space and compared case-sensitively, as KDBX keys are. A custom field's name must be non-empty, unique in the entry, and not one of the five standard names (`Title`, `UserName`, `Password`, `URL`, `Notes`); a name that differs only in case, such as "password", is allowed, as in KDBX. The rules are checked in the form and by `renameField`, which also refuses to rename a standard field. `setField` stays unchecked, because Latchkee itself sets the standard fields through it. The form commits removals first, then renames, then values; a rename onto a name that another row is renaming away from (a swap) is refused in the form. Setting a name that exists updates its value. Renaming keeps the field's position. Field changes go through the same History snapshot as any other entry edit.
*   **Decision 17 (Release Build, Phase 4):** Debug keeps Automatic signing with the Apple Development certificate. The Release configuration (an xcodegen `configs: Release:` block) signs manually with the Developer ID Application certificate and the provisioning profile "Latchkee Developer ID", which carries `keychain-access-groups` (Decision 10). Hardened Runtime is already on. `Info.plist` takes its versions from `$(MARKETING_VERSION)` and `$(CURRENT_PROJECT_VERSION)`. `scripts/release.sh` runs on the owner's Mac only: it archives, exports with method `developer-id`, builds a disk image with `hdiutil`, signs the disk image with `codesign --timestamp`, notarizes it with `xcrun notarytool submit --keychain-profile latchkee-notary --wait`, staples the ticket to the disk image, and checks it with `spctl`. The app inside is not stapled separately, so an app copied out of the disk image needs a network connection the first time it opens, for Gatekeeper's online check. Because CI builds the committed `Latchkee.xcodeproj` without running `xcodegen`, every `project.yml` change also commits the regenerated project. The version comes from the git tag (`vX.Y.Z` → `MARKETING_VERSION`); the build number is `git rev-list --count HEAD`. There is no updater (Non-Goal 8).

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

### CUJ 6: Attach a Certificate and Read a License Key (Phase 4)
*   **Given**: An unlocked database and an entry open in the editor.
*   **When**: The user drops `server.crt` and `license.txt` on the Attachments section, clicks Done, and saves with `⌘S`. Later the user selects the entry, copies the license key from the inspector, and exports `server.crt` with Export….
*   **Then**:
    *   Both files are listed with their sizes, and both are flagged and held in `SecureBytes` (Decision 14).
    *   The inspector shows the text of `license.txt`; Copy puts it on the clipboard as a concealed, current-Mac-only item that clears after 30 seconds.
    *   Export writes `server.crt` only to the file named in the save panel.
    *   `keepassxc-cli attachment-export` returns both files byte-identical.
    *   After lock, the attachment bytes are wiped.

### CUJ 7: Reorganize Groups (Phase 4)
*   **Given**: An unlocked database.
*   **When**: The user creates a group "Banking" from the sidebar, drags three entries and a subgroup into it, deletes an old group, and later empties the Recycle Bin.
*   **Then**:
    *   Each move sets `LocationChanged` and, in KDBX 4.1, `PreviousParentGroup` (Decision 15).
    *   The deleted group and everything in it appear in the Recycle Bin until it is emptied.
    *   Emptying asks first, naming how many groups and entries will go, then adds a `DeletedObjects` record for each.
    *   The KeePassXC app shows the same tree after saving, and a merge with an older copy does not bring the deleted items back.

### CUJ 8: Remove a Secret Attachment (Phase 4)
*   **Given**: An entry with an attachment `old.key`.
*   **When**: The user removes `old.key`, clicks Done, and saves.
*   **Then**:
    *   The entry no longer lists `old.key`. The previous version in History still does, because the edit snapshots the entry first.
    *   The bytes stay in the file while any History version refers to them. History is trimmed (by `HistoryMaxItems` or `HistoryMaxSize`) when the same entry is edited again; the next save after that drops the bytes (Decision 13).
    *   Local backups keep the bytes until they rotate out (Non-Goal 11).

### CUJ 9: Add a Protected Custom Field (Phase 4)
*   **Given**: An entry open in the editor.
*   **When**: The user adds a field "Recovery code", marks it protected, and saves.
*   **Then**: The inspector shows it hidden behind Reveal, like the password. The KeePassXC app shows it as protected.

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
   * **Memory Management**: Implements `SecureBytes`, allocating each buffer separately (no `mlock`) and zeroing it on deinitialization via `memset_s`.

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
│ Populate VaultActor (SecureBytes + memset_s)           │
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

### Phase 4 Changes to the Pipeline

```text
 open:  file ─► decrypt ─► gunzip ─► payload [UInt8] (wiped after parse, as today)
                                       │
                         InnerHeader(parsing:)
                           ├─ 0x02 stream key ──► SecureBytes             (step 1; today [UInt8])
                           └─ 0x03 binaries   ──► InnerHeader.Binary
                                                   ├─ flag bit 0 set ──► .protected(SecureBytes)  (step 4)
                                                   └─ flag clear     ──► .plain([UInt8])
                         KDBX4XMLParser.parse ──► KDBXNode tree (<Binary><Value Ref="n"/> = pool index)

 edit:  TreeEditor ──► tree changes (fields, groups, attachment references)
                    └► appendProtectedBinary ──► InnerHeader.addProtectedBinary ──► new protected item (always appended)

 save:  KDBX4Writer.serialize(document)
          copy ──► AttachmentCompactor.compact(root:binaries:) ──► (root', binaries')   every save
          root' + binaries' ──► payload buffer (wiped after encryption, as today) ──► Data
        the in-memory document is not replaced
```

**Compaction** (`AttachmentCompactor.compact`, a pure function; Decision 13) is described here once:

1.  Walk the tree in document order. For each entry, visit its own `<Binary>` references, then those of each version in its History.
2.  Give each referenced old index a new index in first-use order. Items with equal bytes (`SecureBytes` compares in constant time) share one new index; the merged item is protected if any source was.
3.  Rewrite every `Value@Ref`. Remove a `<Binary>` whose `Ref` points outside the pool: it has no data, and keeping its number could make it point at a different file after renumbering (Alternative 16).
4.  Drop items nothing refers to.

Two documents are equal after compaction when their trees are equal ignoring `Value@Ref`, and every `<Binary>` resolves to equal bytes. Compacting a compacted document changes nothing.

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

### Alternative 13: Compact the Attachment Pool Only After an Attachment Edit instead of Decision 13
*   **Pros**: Saving with no attachment edits writes the pool unchanged, so the raw pool round-trips byte for byte.
*   **Cons**: Whether unused data is dropped depends on what the user did in the session, not on the file. The same content saved twice can produce different pools.
*   **Reason for Rejection**: The owner chose every-save compaction to match KeePass 2.x and KeePassXC (Question 5).

### Alternative 14: Never Compact the Pool instead of Decision 13
*   **Pros**: No risk of dropping data that some client references in a way Latchkee does not parse.
*   **Cons**: The file only grows. A removed private key stays in the file after every History version that referred to it is trimmed, until another client saves the database.
*   **Reason for Rejection**: Removing a secret attachment should eventually remove it from the file (CUJ 8). History and backups still keep it for a while (Non-Goal 11).

### Alternative 15: Hold Every Attachment in `SecureBytes` instead of Decision 14
*   **Pros**: Unflagged secrets saved by other clients are wiped on lock too, and the pool item needs only one form.
*   **Cons**: Latchkee would no longer mirror the file's own flag in memory. The memory cost is about the same as `[UInt8]`, because `SecureBytes` does not `mlock`.
*   **Reason for Rejection**: The owner chose to let the file's flag decide and to flag every added file (Question 4), knowing the cost is about equal. Unflagged keys from other clients are a Known Limit.

### Alternative 16: Keep References to Missing Pool Items at Their Old Number
*   **Pros**: Latchkee removes nothing from the XML.
*   **Cons**: After compaction renumbers the pool, the old number can point at a different, real attachment.
*   **Reason for Rejection**: A reference that silently points at the wrong file is worse than removing one that points at nothing.

--------------------------------------------------------------------------------

## Non-Functional Requirements

### Security & Privacy
*   **Memory Zeroization**: Memory allocations containing passwords or derived keys must be held within `SecureBytes`. `SecureBytes` allocates each buffer separately, does not `mlock` it, and executes `memset_s` upon deallocation. This protection is best effort; Known Limits (Phase 4) lists the copies it does not cover. Non-secret metadata and parsed XML buffers reside in normal heap memory.
*   **Key Protection**: Master keys are never written to disk in plaintext. Touch ID enrollment stores composite keys in the Data Protection Keychain using `kSecAccessControlBiometryCurrentSet`, validated via the hardware Secure Enclave.
*   **Pasteboard Isolation**: Secrets exported to `NSPasteboard` must be isolated from Universal Clipboard via `prepareForNewContents(with: .currentHostOnly)` and tagged with `org.nspasteboard.ConcealedType` and `org.nspasteboard.AutoGeneratedType`.
*   **Sandbox Compliance**: Operates under macOS App Sandbox restrictions (`com.apple.security.app-sandbox`), retaining file access exclusively through user-granted Security-Scoped Bookmarks (`startAccessingSecurityScopedResource()`).
*   **Entity Injection Defense**: `Foundation.XMLParser` runs with `shouldResolveExternalEntities = false` to eliminate XML external entity (XXE) attacks.

### Performance & Latency
*   **Key Derivation**: Key derivation cost is set by the database, not the app. The app runs it off the main thread and shows a progress indicator with a Cancel button. `libargon2` cannot be interrupted mid-run, so Cancel returns the UI to the unlock screen at once and discards the result when the background call finishes.
*   **Search Latency**: Search over 5,000 entries returns ranked results in under 5 ms on Apple Silicon (measured in `SearchIndexTests`).
*   **Memory Footprint**: Idle memory with a 5,000-entry database unlocked stays under 80 MB (revised from 50 MB, Question 8), measured with `footprint` 30 seconds after unlock (item 57). **Current: 77 MB (2026-11-21).**
    *   **Measured 2026-11-21: 113 MB (over the limit; step 2 is blocked, Question 8).** Release build (Apple Development signing), `large-5000.kdbx` from `LargeDatabaseTests`, unlocked, `footprint Latchkee`; peak during unlock 182 MB. `heap Latchkee` puts 78.8 MB in malloc, of which: 31.1 MB in 110,050 `[KDBXNode]` children arrays; 9.4 MB in 159,934 `CFString` objects, which are the element names `XMLParser` hands over as bridged `NSString`s, one per node, kept as each node's `name`; 8.6 MB of other allocations; 2.2 MB of `[UInt8]`; 1.0 MB of attribute arrays; 0.8 MB for the search index. The remaining ≈34 MB is the app and its frameworks (SwiftUI, CoreAnimation, mapped files). Cause: the per-node cost of the node tree (≈400,000 nodes for 15,000 entry versions), not the secrets or the search index.
    *   **After the first fix, 2026-11-21: 97 MB (still over).** The parser now stores names and text as native Swift strings (long names shared), and `KDBX4Reader` drains `XMLParser`'s autoreleased strings and keeps a compacted copy of the tree (`KDBXNode.compacted()`). Locked, the app is 29 MB, so the unlocked database costs ≈68 MB: 28.1 MB in `[KDBXNode]` children arrays (110,050 arrays, 56-byte nodes), 7.0 MB of string storage, 7.9 MB of other allocations. Freed parse memory is returned a few seconds after unlock, so the measurement waits 30 seconds. Reaching 50 MB needs a change to how the tree is stored; the owner decides how (Question 8).
    *   **After packing History (owner's choice), 2026-11-21: 81 MB (still over).** Each entry's `History` children are kept as one `PackedNodes` buffer in `SecureBytes` (Decision 6 amended below). Malloc in use is 55.7 MB: 10.1 MB of `[KDBXNode]` arrays (35,050), 7.8 MB of `SecureBytes` buffers (5,000 packed Histories and 5,000 passwords), 7.8 MB of unattributed allocations, 2.3 MB of string storage, 2.2 MB in 20,014 `[UInt8]` arrays, and SwiftUI and runtime metadata.
    *   **After packing History during parsing, 2026-11-21: 77 MB (still over); peak during unlock 138 MB (was 182 MB).** The parser packs each `History` as soon as it ends, so the full History tree never exists; it parses the payload in place instead of copying the XML into `Data`; and the app calls `malloc_zone_pressure_relief` after unlock. With allocation stack logging, the app's own data is ≈27 MB (tree arrays 10.9 MB, packed History and passwords 7.8 MB, strings 2.9 MB, search index and references 3.5 MB); SwiftUI holds the rest of what was unattributed. The default malloc zone keeps ≈18 MB of freed blocks it does not return.

### Reliability & Data Integrity
*   **Round-Trip Fidelity**: Parsing and saving an unchanged database yields zero semantic difference for the KeePassXC fixtures, and for fixtures from KeePass 2.x, Strongbox, and KeePassium once they exist (Question 6).
*   **Atomic Writes**: A crash or power loss during save leaves either the old or the new database on disk, never a partial one. Local and cloud folders use the system item-replacement folder and `replaceItemAt` (Decision 5); network volumes use a temporary file next to the database and `rename(2)` (Decision 8).
*   **Outside-Change Check**: Every save first compares the file's modification date, size, and SHA-256 with the values recorded at load and refuses on mismatch.
*   **Snapshot Backups**: At most 10 timestamped backups in `~/Library/Application Support/Latchkee/Backups/` (inside the sandbox container).

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Phases run in order; each ends with its tests passing.
*   **Phase 1 (read-only)**: header, KDF, decryption, gzip, inner header, XML node tree, model views, search, split view, unlock with master password and keyfile.
*   **Phase 2 (platform)**: Touch ID, bookmarks, clipboard service, auto-lock, global hotkey, command bar.
*   **Phase 3 (editing and saving)**: tree edits, History, password generator, KDBX4 writer, both save paths, backups, outside-change check.
*   **Phase 4 (completion and release)**, one pull request per step, numbered 1–5 and merged in this order (Question 3):
    *   **Step 1, release gates**: the inner stream key moves into `SecureBytes`; the KeePassXC fixtures (item 48); the mutation fuzz harness (item 49); the coverage gate (item 56); the 5,000-entry memory measurement (item 57). Done first because step 4 changes the attachment pool, and its tests need the attachment fixture and the fuzz harness.
    *   **Step 2, custom fields** (Decision 16, CUJ 9).
    *   **Step 3, groups** (Decision 15, CUJ 7).
    *   **Step 4, attachments** (Decisions 13 and 14, CUJs 6 and 8). Cannot start until `kxc-argon2d-aes-entries.kdbx` exists (item 48).
    *   **Step 5, signed release** (Decision 17).
    *   Each step ends with `swift build -c release`, `swift test`, the app build with warnings as errors, and its manual checks in the Verification Plan passing.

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
*   **Proposed Changes**: `final class SecureBytes: @unchecked Sendable` backed by its own allocation (the `SecureArena` of item 10 was not built; see item 10). API: `init(count:)`, `init(copying: some Collection<UInt8>)`, `withUnsafeBytes`, `withUnsafeMutableBytes`, `wipe()`. `deinit` calls `memset_s` and frees the buffer. No `description`, no `Codable`. `@unchecked Sendable` is sound only because each instance is immutable after creation except through `wipe()`, and it has no shared bookkeeping.

##### 10. `SecureArena.swift` (Dropped)
*   **Type / Scope**: Locked memory allocator. Not built and dropped in Phase 4: `SecureBytes` allocates each buffer separately without `mlock`, and lock wipes secrets by releasing the document, whose `SecureBytes` wipe in `deinit`.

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
*   **Proposed Changes**: `setField`, `addEntry`, `deleteEntry` (moves to Recycle Bin group if enabled, otherwise adds a `DeletedObjects` record), `moveEntry` (sets `PreviousParentGroup` for KDBX 4.1). Before any entry edit: copy the entry node without its `History` into `History`, set `Times/LastModificationTime`, trim by `HistoryMaxItems` and `HistoryMaxSize`. Phase 3 does not add, remove, or replace attachments: binary references (`<Binary><Value Ref="n"/>`) in the XML index into the inner-header attachment pool, and the writer emits that pool unchanged, so the indexes stay valid. Attachment editing is a later change that must rebuild the pool and renumber references together (Phase 4, Decision 13).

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
*   **Proposed Changes**: `HeaderTests`, `KeyDerivationTests` (Argon2 RFC 9106 vectors, AES-KDF vector), `CipherTests` (RFC 7539 ChaCha20, Salsa20 vectors, AES-CBC), `ZlibCodecTests` (valid, bad CRC, bomb limit), `InnerHeaderTests`, `CompositeKeyTests` (all four keyfile kinds), `ReaderFixtureTests` (every fixture opens or throws the expected `KDBXError`), `SecureBytesTests` (wipe on free), `RoundTripTests` (Phase 3: open → save unchanged → re-open → node trees equal), `XMLTreeWriterTests` (escaping, attribute order, control characters).

##### 45. `Tests/LatchkeeCoreTests/MutationFuzzTests.swift` (Create)
*   **Type / Scope**: Fuzz-style tests. libFuzzer is not available in Xcode's toolchain, so a seeded mutation harness is used instead. Specified in Phase 4 item 49, which replaces the earlier plan.

##### 46. `Tests/LatchkeeModelTests/TreeEditorTests.swift`, `Tests/LatchkeeSecurityTests/PasteboardServiceTests.swift`, `Tests/LatchkeeSearchTests/SearchIndexTests.swift` (Create)
*   **Type / Scope**: Unit tests.
*   **Proposed Changes**: History copy and trimming, `DeletedObjects`, `PreviousParentGroup`; pasteboard types, `changeCount` rule, clear on lock; search ranking and the 5 ms / 5,000-entry benchmark.

#### Phase 4

Each step's pull request lists the items it touches; an item that spans steps says which part belongs to which step. Existing tests that a step breaks are named in item 55.

##### 47. `Sources/LatchkeeCore/SecureBytes.swift`, `ByteReader.swift`, `InnerHeader.swift`, `InnerStream.swift`, `ChaCha20.swift`, `CipherEngine.swift` (Modify, steps 1 and 4)
*   **Type / Scope**: Secret handling and the attachment pool.
*   **Proposed Changes**:
    *   **Step 1:**
        *   `SecureBytes` gains `public init<E: Error>(count: Int, fill: (UnsafeMutableRawBufferPointer) throws(E) -> Void) throws(E)`, which runs `fill` once over the new buffer. Instances stay immutable after creation, so the `@unchecked Sendable` reasoning in item 9 still holds. Inside `LatchkeeCore`, the existing internal `withUnsafeMutableBytes` may be used instead.
        *   `ByteReader` gains `readSecure(_ count:) -> SecureBytes`, which copies from the payload without an intermediate array. `InnerHeader(parsing:)` reads each field's id and length first, then reads the value with `readSecure` for field `0x02` (and, in step 4, for flagged `0x03` items) and with `read` otherwise.
        *   `InnerHeader.streamKey` becomes `SecureBytes`; `serialize()` writes it through `withUnsafeBytes`. The comment "Moves into SecureBytes with design item 9" is removed.
        *   `InnerStream.init(cipher:key:)` takes `SecureBytes`. The SHA-512 digest is copied into an array that is wiped after the cipher is set up; the `SHA512.Digest` value itself cannot be wiped. Salsa20 stays unsupported and keeps throwing as today.
        *   `ChaCha20` gains `mutating func wipe()`, which zeroes `state`, and `refill` zeroes its working copy `x` before returning. `InnerStream.wipe()` calls it; the parser and tree writer call `InnerStream.wipe()` when they finish, and `CipherEngine` calls `ChaCha20.wipe()` after the payload cipher.
    *   **Step 4:**
        *   `InnerHeader.Binary` becomes `flags: UInt8` plus `content: Content`, where `enum Content { case protected(SecureBytes), plain([UInt8]) }`, with `size` and `isProtected`. `serialize()` writes either form.
        *   `public mutating func addProtectedBinary(_ bytes: SecureBytes) -> Int` appends `.protected` with flags `0x01` and returns its index. It does not look for equal content (Decision 13).
*   **Why**: Goal 9 (the stream key decrypts every protected field and is still an ordinary array) and Decision 14.

##### 48. `Tests/LatchkeeCoreTests/Fixtures/` and `Fixtures/README.md` (Modify, step 1)
*   **Type / Scope**: Test databases.
*   **Proposed Changes**: `keepassxc-cli` 2.8.0 only makes KDBX 3.1 files, so the owner makes every fixture below in the KeePassXC app, with the README's names and its ≈100 ms key-derivation cost:
    *   `kxc-argon2d-aes-entries.kdbx`, extended from its README row: the two entries from the KDBX 3.1 fixture in two groups; an entry edited once so it has History; a protected custom field "Recovery code"; `server.crt` on one entry; one file attached to both entries; a file attached and then removed, so that only History refers to it; one custom icon. **Step 4 cannot start until this file exists.**
    *   `kxc-argon2id-chacha20.kdbx`, `kxc-aeskdf-kdbx4.kdbx`, `kxc-uncompressed.kdbx`, the four `kxc-keyfile-*.kdbx` files, and `kxc-twofish.kdbx`, as their README rows describe.
    *   The README moves each row to "Present" when the file exists and records the flags byte of each attachment, read with `FixtureCatalog.attachmentFlags(_:)` (item 55).
    *   `kp2-aeskdf-aes.kdbx`, `strongbox-argon2id.kdbx`, and `keepassium-argon2id-chacha20.kdbx` stay under "Still needed" (Question 6).
*   **Why**: Goal 9. The writer has never seen attachments, History, or custom icons from a real client.

##### 49. `Tests/LatchkeeCoreTests/MutationFuzzTests.swift` (Create, step 1)
*   **Type / Scope**: Fuzz-style tests. Replaces the plan in item 45.
*   **Proposed Changes**:
    *   The suite is `.serialized`. It fuzzes every fixture that `FixtureCatalog` (item 55) marks as opening.
    *   For each, the existing `RealFixture` helper (`KDBX4BlockStreamTests.swift`) is generalized to take a fixture and its key: it opens the file once, which runs key derivation once, and keeps the derived `PayloadKeys` and each stage's valid input. Key derivation never runs on mutated input.
    *   Five stages are fuzzed by calling them directly with a mutated copy of their valid input: `KDBX4Header(parsing:)`, `KDBX4BlockStream.read` with the fixed keys, `ZlibCodec.decompressPayload`, `InnerHeader(parsing:)`, and `KDBX4XMLParser.parse`. Mutations (bit flips, truncations, length-field changes) come from a seeded generator.
    *   Before each case, the test writes the fixture, stage, and seed to `.build/fuzz-current-case`, with the path built from `#filePath`. A trap that kills the process still leaves the case on disk, and CI prints the file when the test step fails.
    *   `LATCHKEE_FUZZ_ITERATIONS` is the count per fixture per stage, default 2,000. The step 1 pull request measures the suite's CI time and lowers the default if the CI job would pass 15 minutes.
    *   It passes when every case returns or throws `KDBXError`.
    *   Round-trip property, 1,000 cases: a random tree written by `XMLTreeWriter` re-parses to an equal tree. Generator rules: ASCII element names; unique attributes in name order and no `Protected` attribute; text only on leaf nodes, non-empty, from characters XML 1.0 allows; `.protected` content with random bytes; depth under 256.
    *   Large runs are local: `LATCHKEE_FUZZ_ITERATIONS=200000 swift test --filter MutationFuzzTests`.
*   **Why**: Goal 9. The parser reads untrusted files.

##### 50. `Sources/LatchkeeModel/TreeEditor.swift` and `Entry.swift` (Modify, steps 2–4)
*   **Type / Scope**: Edits.
*   **Proposed Changes**:
    *   **Step 2:**
        *   The `updateEntry` closure becomes `(inout EntryChanges) throws(TreeEditError) -> Void`.
        *   `EntryChanges.renameField(_ old: String, to new: String) throws(TreeEditError)` changes `<Key>` in place. It throws `invalidFieldName` when the new name breaks Decision 16 or either name is a standard field.
        *   `setField` and `removeField` are unchanged.
        *   `Entry.standardKeys` becomes `public`, so the form uses the same list.
        *   **As built:** the form's name checks live in `LatchkeeModel` as `CustomFieldNames.problems(_:)`, so they are unit-tested; the app maps each problem to its message. A new row may take a name another row is renaming away from, because renames are applied before new fields. Swift does not infer typed throws for closures, so a closure that throws must be written `{ (changes: inout EntryChanges) throws(TreeEditError) in ... }`. `addEntry`'s trailing `changes` closure (planned for step 4) was added in step 2, so a new entry gets its custom fields without a History version.
    *   **Step 3:**
        *   `addGroup(to parent: UUID, name: String) throws(TreeEditError) -> UUID`: a new UUID, `IconID` 48, and `newTimes`; appended as the parent's last child.
        *   `updateGroup(_ id: UUID, name: String, notes: String, iconID: Int) throws(TreeEditError)`, with the Decision 15 rules for `CustomIconUUID` and `<Notes>`; sets `LastModificationTime`.
        *   `moveGroup(_ id: UUID, to parent: UUID) throws(TreeEditError)`, which sets `LocationChanged` and, in KDBX 4.1, `PreviousParentGroup` before `Times`, as `moveEntry` does.
        *   `deleteGroup(_ id: UUID) throws(TreeEditError)` and `emptyRecycleBin() throws(TreeEditError)`, with the Decision 15 rules. `TreeEditError` gains `invalidMove` and `cannotDelete`.
        *   `isInside(_ id: UUID, group: UUID) -> Bool` moves here from `VaultModel.isInGroup` and replaces the direct-parent check in `isInRecycleBin`. This fixes a mismatch: today the UI treats an entry in a subgroup of the bin as a permanent delete, but `deleteEntry` moves it again.
        *   `recordDeletion(of:time:)` gains a `time:` parameter so one delete shares one time. `ensureRecycleBin` and `newTimes` are reused.
        *   **As built:** `Vault` gains `group(id:)` and `parentGroupID(of:)`; `TreeEditor` gains `deletionCounts(of:)` for the confirmation text, and `isInRecycleBin(_:)` and `recycleBinEnabled` become public. `updateGroup` removes `CustomIconUUID` only when the icon number changes, so saving a group's name keeps its custom icon, and an unchanged update does not touch `LastModificationTime`. A drop of an item that is already in the recycle bin onto the bin, or a group inside it, is refused, so a drag can never delete permanently; a group that contains the bin can be moved but not deleted.
    *   **Step 4:**
        *   `appendProtectedBinary(_ bytes: SecureBytes) -> Int` calls `document.innerHeader.addProtectedBinary` and returns the index. It does not touch any entry.
        *   `EntryChanges.addAttachment(name: String, ref: Int) throws(TreeEditError)` inserts `<Binary><Key>name</Key><Value Ref="n"/></Binary>` after the existing `<String>` and `<Binary>` elements and before `AutoType` and `History`. It throws the new `TreeEditError.duplicateAttachmentName` if the name is taken. `EntryChanges.removeAttachment(_ name: String)` removes one.
        *   `addEntry` gains a trailing `(inout EntryChanges) throws(TreeEditError) -> Void` closure, applied before the entry is inserted, so a new entry with fields or attachments gets no History version.
        *   `estimatedSize` takes `[InnerHeader.Binary]` and reads `size`.
*   **Why**: Goals 10–12. One form save stays one `updateEntry` call and one History version (the `EntryChanges` contract).

##### 51. `App/Views/EntryEditorView.swift`, `App/Views/EntryDetailView.swift`, `App/Views/VaultSplitView.swift` (Modify, steps 2 and 4)
*   **Type / Scope**: UI.
*   **Proposed Changes**:
    *   **Step 2, sheet binding:** `EntryEditorView` edits `model.editingEntry` through a binding instead of its own `@State` copy (today `VaultSplitView` passes the form in and the view copies it). Every keystroke and every added file is then in the model's copy, which is what auto-lock commits.
    *   **Step 2, fields:** `EntryForm` gains `fields: [FieldRow]` (original name or nil, name, value `String`, protected flag), seeded from `Entry.customFields`. A Fields section shows each row as a name field, a value field (`SecureField` when protected), a protect toggle, and a remove button, with Add Field below. Errors appear under the row: "Enter a field name.", "Another field is already named “X”.", "“X” is a standard field name.", and "Rename one of these fields first; two fields can't swap names in one edit." Done is disabled while any row has an error.
    *   **Step 4, editor:** an Attachments section lists each file with its name, size, and a Remove button, plus Add File… (`NSOpenPanel`, several files) and a drop target. Pending adds are `SecureBytes` in the form and are released, and so wiped, when the form is cancelled. Names are made unique with " (2)" as they are added. The 10 MiB warning appears as a line under the file's row.
    *   **Step 4, inspector:** the existing Attachments section (driven by `Entry.attachments`) gains Export… on each row. For an attachment of 1 byte to 64 KiB that decodes as UTF-8, a monospaced `Text` without `.textSelection` appears below the row, with a Copy button (Decision 14). The row creates the `String` when it appears and drops it when it disappears.
*   **Why**: Goals 10 and 12, CUJs 6, 8, and 9.

##### 52. `App/Views/VaultSplitView.swift`, `App/Views/GroupEditorView.swift`, `project.yml`, `Latchkee.xcodeproj` (Modify / Create, step 3)
*   **Type / Scope**: UI.
*   **Proposed Changes**:
    *   **Sidebar context menu:** New Group, Edit Group…, Delete Group, and, on the bin, Empty Recycle Bin…, each disabled where Decision 15 refuses it.
    *   **Confirmation:** a permanent delete or Empty Recycle Bin asks "Delete N groups and M entries permanently? This can't be undone." with Delete and Cancel.
    *   **Drag:** entry rows and sidebar groups are `.draggable` with `VaultItemRef`, a `Codable`, `Transferable` enum (`entry(UUID)`, `group(UUID)`) using the exported type `io.github.ram-govi.latchkee.item`, declared under `UTExportedTypeDeclarations` in `project.yml`; the regenerated project is committed. Sidebar groups and "All Entries" use `.dropDestination(for: VaultItemRef.self)`. The payload closure stores the item in `VaultModel.draggingItem`, which is replaced when the next drag starts and cleared by every drop. A group highlights only when `model.canDrop(on:)` is true, and the drop action checks `canDrop` again before moving.
    *   **`GroupEditorView` (Create):** a sheet with Name (required), Notes, and an icon picker over the standard KeePass icons from `KeePassIcon` (item 60); Cancel and Done.
*   **Why**: Goal 11, CUJ 7.

##### 53. `App/VaultModel.swift` and `App/LatchkeeApp.swift` (Modify, steps 2–4)
*   **Type / Scope**: App state and menus.
*   **Proposed Changes**:
    *   **Step 2:** inside its one `updateEntry` call, `commit(_:)` applies field removals, then renames, then values, then the standard fields. A new `TreeEditError` case gets its own message instead of today's "it no longer exists". Auto-lock commits an open form only when Done would be enabled; a form with errors is discarded.
    *   **Step 3:**
        *   `VaultModel` gains `addGroup`, `editingGroup: GroupForm?`, `commitGroup`, `moveItem(_:to:)`, `deleteGroup`, `emptyRecycleBin`, `draggingItem`, and `canDrop(on:)`. Each edit runs through `apply`, so "Edited" and the unsaved-change prompts work. `isInGroup` moves to `TreeEditor` (item 50).
        *   An open group sheet is handled like an open entry sheet in three places: the quit check in `LatchkeeApp.swift` (`hasUnsavedChanges || editingEntry`), `resolveUnsavedChanges` when closing, and auto-lock, which commits a valid group form and discards an invalid one.
        *   Menus: File › New Group (`⇧⌘N`), enabled when unlocked and the target group is not inside the bin. Edit › Edit Group…, enabled when a group is selected. Edit › Delete Group, enabled when the selected group is not the root, the bin, or a group containing the bin. Edit › Empty Recycle Bin…, enabled when the bin exists and has children. The existing entry Delete command is unchanged and does not apply to groups.
    *   **Step 4:**
        *   `addAttachments(_ urls:)` reads each file into `SecureBytes` (Decision 14) and appends it to `editingEntry`, renaming duplicates.
        *   `commit(_:)` first calls `TreeEditor.appendProtectedBinary` for each pending file, then makes its one `updateEntry` call, which also applies `addAttachment(name:ref:)` and `removeAttachment`. A new entry uses `addEntry`'s closure instead.
        *   `exportAttachment(entry:name:)` shows `NSSavePanel`, makes one `Data` copy, and calls `write(to:)` without options.
        *   `save` installs the in-memory document, not the compacted copy, as today (Decision 13). `KDBXError.payloadTooLarge` shows the Decision 14 message.
*   **Why**: Goals 10–12. Every command needs a menu path (macOS convention).

##### 54. `project.yml`, `Latchkee.xcodeproj`, `scripts/release.sh`, `scripts/ExportOptions.plist`, `README.md` (Modify / Create, step 5)
*   **Type / Scope**: Distribution.
*   **Proposed Changes**:
    *   **`project.yml`:** the Info.plist versions come from `$(MARKETING_VERSION)` and `$(CURRENT_PROJECT_VERSION)`, with base values 0.1.0 and 1. A `configs: Release:` block sets manual signing with "Developer ID Application" and the profile "Latchkee Developer ID". Debug is unchanged. The regenerated project is committed.
    *   **`ExportOptions.plist`:** method `developer-id`, the team ID from `project.yml`, manual signing, the Developer ID Application certificate, and the profile "Latchkee Developer ID" for `io.github.ram-govi.latchkee`.
    *   **`release.sh`:** stops unless the working tree is clean and `HEAD` has a `vX.Y.Z` tag. It then regenerates the project; archives with `-project Latchkee.xcodeproj` to `build/Latchkee.xcarchive`, passing the tag's version and `git rev-list --count HEAD` as the build number; exports to `build/export`; builds `build/Latchkee-X.Y.Z.dmg` with `hdiutil`; signs it with `codesign --timestamp`; notarizes it with `notarytool --keychain-profile latchkee-notary --wait`; staples it; and fails unless `spctl -a -t open --context context:primary-signature -v` (stderr captured) reports `accepted` and `source=Notarized Developer ID`.
    *   **`README.md`:** the Decision 12 tagline, requirements (macOS 14), how to build and test, the fixture password convention, the Non-Goals, how to run `release.sh`, and one-time release setup: install the Developer ID Application certificate; create a Developer ID provisioning profile named "Latchkee Developer ID" for `io.github.ram-govi.latchkee` with `keychain-access-groups`; run `xcrun notarytool store-credentials latchkee-notary`.
    *   **As built:** before archiving, `release.sh` also checks that a Developer ID Application certificate and the "Latchkee Developer ID" profile are installed, and that regenerating the project leaves the tree clean. After export it checks the app's signature, that its entitlements include `keychain-access-groups`, and that Hardened Runtime is on. The disk image holds the app and an `/Applications` link. Not yet run end to end: the certificate, profile, and notary credentials are the owner's one-time setup (README.md).
*   **Why**: Goal 13, Decision 17. Item 6 called for a README that was never written.

##### 55. `Tests/LatchkeeCoreTests/FixtureCatalog.swift` (Create) and existing tests (Modify, steps 1–4)
*   **Type / Scope**: Unit tests. Each entry is a statement the test checks.
*   **Proposed Changes**:
    *   **Step 1:**
        *   `FixtureCatalog` lists each fixture with its password (or none), its keyfile (or none), and its expected result: opens, or the `KDBXError` it throws (`kxc-twofish.kdbx`, the KDBX 3.1 file). It also provides `attachmentFlags(_:)`.
        *   `XMLTreeWriterTests`, `KDBX4XMLParserTests`, and `ModelViewTests` build `InnerStream` keys as `[UInt8]`; they pass `SecureBytes` instead.
        *   Every catalog fixture that exists gives its expected result; one that does not exist is skipped with `.enabled(if:)`, not failed.
        *   For every fixture that opens: open → save unchanged → re-open gives a tree equal to the original, ignoring `Value@Ref`, and every `<Binary>` in an entry or History resolves to identical bytes.
    *   **Step 2, `TreeEditorTests`:** renaming to an empty, duplicate, or standard name throws `invalidFieldName`; renaming a standard field throws; a field named "password" next to "Password" is allowed; renaming keeps the field's position; removing A and renaming B to A in one commit succeeds; `addEntry` with only standard fields still works; a protected field saves and re-opens as protected; one form save adds one History version.
    *   **Step 3, `TreeEditorTests`:**
        *   moving a group into itself, into a descendant, and moving the root or the bin each throw `invalidMove`; deleting the root, the bin, or a group containing the bin throws `cannotDelete`; emptying a missing bin throws `cannotDelete`;
        *   `addGroup` creates a group with `IconID` 48 under the parent; `updateGroup` changes `LastModificationTime` and a standard icon removes `CustomIconUUID`;
        *   deleting a group outside the bin moves it into the bin; deleting a group two levels inside the bin removes it permanently; deleting an entry in a subgroup of the bin removes it permanently;
        *   a permanent delete of a nested group adds one `DeletedObjects` record per group and entry, all with the same time;
        *   emptying the bin leaves it with no children;
        *   `PreviousParentGroup` is written for KDBX 4.1 and not for 4.0; moving to the current parent changes nothing;
        *   a permanently deleted group named in `Meta/LastSelectedGroup` is replaced by the all-zero UUID.
    *   **Step 4:**
        *   `InnerHeaderTests` (which builds `.init(flags:data:)`) and `TreeEditorTests` (which passes sizes to `estimatedSize`) move to the new `Binary` and `estimatedSize` forms.
        *   `TreeEditorTests`: adding an attachment appends a protected pool item even when an equal unflagged item exists; adding a taken name throws `duplicateAttachmentName`; a new attachment goes after existing ones; one commit with two files and a field change adds one History version; a new entry created with attachments has no History; removing an attachment keeps the reference in the new History version.
        *   `InnerHeaderTests`: a flagged item parses as `.protected` and re-serializes byte-identical; once the last `KDBX4Document` holding it is released (what lock does), a weak reference to the item's `SecureBytes` is nil, so its `deinit` has wiped it.
        *   `KDBX4WriterTests`: a document whose payload would pass 512 MiB throws `payloadTooLarge` (tested by lowering the limit through an internal parameter).
*   **Why**: Goals 8–12.

##### 56. `.github/workflows/ci.yml` (Modify, step 1)
*   **Type / Scope**: CI.
*   **Proposed Changes**:
    *   Build and Test run with `--enable-code-coverage`.
    *   A Coverage step reads the JSON at `swift test --show-codecov-path` and, with `jq`, sums covered and total lines (`.data[0].files[].summary.lines`) for files under `Sources/LatchkeeCore/` and under `Sources/LatchkeeSecurity/`.
    *   The gate is each module's current coverage, measured and recorded here in the step 1 pull request, capped at 85%. If a baseline is below 85%, raising it is a follow-up.
    *   **Measured 2026-11-21 (step 1):** `LatchkeeCore` 95.70% of 1,813 lines, gate 85%; `LatchkeeSecurity` 81.89% of 845 lines, gate 81%. Raising `LatchkeeSecurity` to 85% is a follow-up.
    *   SwiftPM's JSON (`--show-codecov-path`) covers only one test bundle when a package has several, so `scripts/coverage.sh` exports the merged profile against every test bundle with `xcrun llvm-cov export` and applies the gates.
    *   When the Test step fails, a step prints `.build/fuzz-current-case` if it exists.
*   **Why**: Goal 9. The 85% target has never been measured.

##### 57. `Tests/LatchkeeCoreTests/LargeDatabaseTests.swift` (Create, step 1)
*   **Type / Scope**: Opt-in generator for the memory measurement.
*   **Proposed Changes**:
    *   Runs only when `LATCHKEE_LARGE_DB_PATH` is set. It opens `kxc-argon2d-aes.kdbx`, replaces its root with a hand-built `KDBXNode` tree of 5,000 entries in 20 groups (each with a title, user name, password, URL, 200 characters of notes, and two History versions), and saves it to that path with `KDBX4WriterTests.fastArgon2` and password `test`.
    *   The owner opens it in a Release build, unlocks, waits 30 seconds (freed parse memory is returned a few seconds after unlock), and runs `footprint Latchkee`. The `phys_footprint` value is recorded under Performance & Latency. Over 80 MB, step 2 does not start until the cause is found and fixed (Question 8).
*   **Why**: Goal 9. Measuring the app includes SwiftUI and the search index, which a test process would not.

##### 58. `Sources/LatchkeeCore/AttachmentCompactor.swift` (Create, step 4)
*   **Type / Scope**: Core.
*   **Proposed Changes**: `enum AttachmentCompactor` with `static func compact(root: KDBXNode, binaries: [InnerHeader.Binary]) -> (KDBXNode, [InnerHeader.Binary])`, the pure function described in "Phase 4 Changes to the Pipeline".
*   **As built:** the walk skips subtrees with no `<Binary>`, so most of the tree is not copied. Equal bytes are compared with `InnerHeader.Binary.hasSameBytes(as:)`; a merged item that was plain on one side and protected on the other is copied into `SecureBytes`.
*   **Why**: Decision 13.

##### 59. `Sources/LatchkeeCore/KDBX4Writer.swift`, `KDBX4Reader.swift`, `KDBX4XMLParser.swift`, `XMLTreeWriter.swift`, `KDBXError.swift` (Modify, steps 1 and 4)
*   **Type / Scope**: Core.
*   **Proposed Changes**:
    *   **Step 1:** `KDBX4Writer.serialize` generates the new 64-byte stream key with `SecureBytes(count:fill:)` and `SecRandomCopyBytes`, throwing `randomGenerationFailed` on a bad status as `randomBytes` does today. The two `InnerStream(cipher:key:)` call sites in the parser and tree writer pass `SecureBytes` and call `wipe()` when done.
    *   **Step 4:** `KDBX4Document.innerHeader` becomes `var`, so `TreeEditor` can append to the pool. `serialize` keeps its signature and return type (`Data`); it compacts a local copy with `AttachmentCompactor` before writing and throws the new `KDBXError.payloadTooLarge` when the decompressed payload would exceed `ZlibCodec.defaultMaxOutput`.
*   **Why**: Goal 9 and Decisions 13 and 14.

##### 60. `App/Views/KeePassIcon.swift` (Modify, step 3)
*   **Type / Scope**: UI.
*   **Proposed Changes**: The private `symbols` table becomes an internal list the icon picker can show. The picker shows each icon ID once, even where two IDs share a symbol ("folder" for 4 and 48, "archivebox" for 36 and 50).
*   **Why**: Item 52's icon picker.

##### 61. `Sources/LatchkeeModel/Vault.swift`, `Group.swift`, `Entry.swift` (Modify, step 4)
*   **Type / Scope**: Model views.
*   **Proposed Changes**: `binarySizes: [Int]` is replaced by `binaries: [InnerHeader.Binary]`, passed from `Vault` to `Group` to `Entry`. The existing `Entry.attachments: [AttachmentMetadata]` is kept and reads its size from `binaries`. `Entry` gains `attachmentContent(named:) -> InnerHeader.Binary.Content?` for the inspector and Export.
*   **As built:** `Vault.binaries` is public. Reading a file to attach, naming duplicates, and deciding whether an attachment shows as text live in `LatchkeeModel` as `AttachmentFile`, so they are unit-tested; the app calls them. Step 4 was built before `kxc-argon2d-aes-entries.kdbx` existed (owner's call while away, 2026-11-21): everything is tested with synthetic databases, and the real-client checks (item 48's fixture through `FixtureCatalog`, manual checks 11 and 12) run once the fixture is made.
*   **Why**: Goal 12. The views carry only sizes today, not bytes.

##### 62. `Tests/LatchkeeCoreTests/AttachmentCompactorTests.swift` (Create, step 4)
*   **Type / Scope**: Unit tests.
*   **Proposed Changes**: Two items with equal bytes become one; an item referenced only from History survives; an unreferenced item is dropped; a `<Binary>` whose `Ref` is out of range is removed; a `<Binary>` with no `Ref` is unchanged; a merged item is protected if either source was; new indexes follow first use (each entry, then its History); compacting the result again returns an equal document.
*   **Why**: Decision 13.

##### 63. `docs/designs/latchkee.md` (Modify, steps 1–5)
*   **Type / Scope**: Design.
*   **Proposed Changes**: Step 1 records the coverage baseline (item 56) and the memory number (Performance & Latency) and marks item 48's fixtures as made. Each step updates Known Limits and Open Questions if its work changes them.
*   **Why**: Keeps the design true to what is built.

### Verification Plan

*   **Compilation/Build**: `swift build -c release` and `xcodebuild -project Latchkee.xcodeproj -scheme Latchkee -configuration Release CODE_SIGNING_ALLOWED=NO build` with strict concurrency and warnings as errors. From Phase 4 step 5, `scripts/release.sh` on a tagged commit.
*   **Unit Tests**: `swift test --parallel`, including `MutationFuzzTests` at its default count. Large fuzz runs are local (item 49).
*   **Static Analysis & Linting**: `swift-format lint --recursive Sources App Tests`; Xcode Analyze on the app target.
*   **Test Coverage Requirement**: line coverage of `LatchkeeCore` and `LatchkeeSecurity` at or above the gate in item 56 (target 85%), enforced in CI from Phase 4 step 1.
*   **Manual / Integration (each phase gate)**:
    1. Open every fixture; unsupported ones show the expected message.
    2. Unlock with password + each keyfile kind; Cancel during a slow Argon2 run returns to the unlock screen.
    3. Enroll Touch ID, relaunch, unlock with one prompt; add a fingerprint in System Settings and confirm fallback to the master password.
    4. Copy a password: Maccy/Raycast do not record it, a second Mac signed into the same Apple ID does not receive it, it clears after 30 s, and copying something else first prevents the clear.
    5. Auto-lock after the timeout and on sleep; after lock, the inspector, search results, and clipboard are empty.
    6. Save on each storage type: local APFS folder, OneDrive folder under `~/Library/CloudStorage`, and the owner's NFS mount. For each: the save succeeds, the bookmark still resolves after relaunch, a backup appears, and killing the app during the write (via a debug delay) leaves the old file intact.
    7. Change the file from another machine (NFS) and from OneDrive's web UI; the app shows the conflict sheet on activation and refuses to save over it.
    8. Phase 3 round-trip: save each fixture unchanged and open it in KeePassXC and KeePass 2.x; no data is missing.
    9. Phase 4 memory (item 57): `footprint Latchkee` with the 5,000-entry database unlocked reports `phys_footprint` under 80 MB 30 seconds after unlock, and the number is recorded under Performance & Latency.
    10. CUJ 9: add a protected field "Recovery code" and save. Pass: the KeePassXC app shows the field under Advanced with its value hidden.
    11. CUJ 6: attach `server.crt` and `license.txt` and save. Pass: for each file, `keepassxc-cli attachment-export <db> <entry> <name> out` followed by `cmp <name> out` exits 0; the inspector shows the license text; after Copy, Maccy does not record it. Then create a marker file, Export `server.crt` to an empty folder, and run `find ~/Library/Containers/io.github.ram-govi.latchkee/Data/tmp ~/Library/Containers/io.github.ram-govi.latchkee/Data/Library/Caches <chosen folder> -type f -newer <marker>`. Pass: it lists only the exported file.
    12. CUJ 8: attach `old.key`, 256 KiB of random bytes, and save; then remove it and save. Pass: the KeePassXC app shows `old.key` in the entry's History. Edit the entry more times than `HistoryMaxItems` and save. Pass: the KeePassXC app no longer lists `old.key` in the entry or its History, and the file is at least 200 KiB smaller than before the extra edits.
    13. CUJ 7: copy the database to `older.kdbx`; create nested groups, move entries and groups, delete a group, empty the bin, and save. Pass: the KeePassXC app shows the same tree; after `keepassxc-cli merge <saved> older.kdbx`, `keepassxc-cli ls -R <saved>` lists none of the deleted groups or entries.
    14. Phase 4 step 5: `release.sh` succeeds, which includes its `spctl` check. Pass: in a fresh macOS user account, the app opens with no Gatekeeper warning, and Touch ID enrollment and unlock work.

--------------------------------------------------------------------------------

*Drafted with EGM*
