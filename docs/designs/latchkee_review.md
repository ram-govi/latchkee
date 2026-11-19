# Engineering Review: Latchkey Design (`docs/designs/latchkey.md`)

* **Reviewed Document:** `docs/designs/latchkey.md`
* **Date:** 2026-11-19
* **Verdict:** Ready for Phase 1 after addressing the 5 technical issues below.

---

## Summary

`docs/designs/latchkey.md` is an implementation-ready specification. Decisions 5–12 (sandboxed `.itemReplacementDirectory` saves, the `XMLNode` tree for lossless round-trip, NFS handling, and `BiometryCurrentSet`) close the hardest macOS and KDBX4 pitfalls cleanly.

---

## 1. Bugs & Spec Gaps to Fix

### 1.1 `KeychainManager` `databaseID` Will Orphan Touch ID After Every Phase 3 Save
* **Reference:** `docs/designs/latchkey.md` line 510
* **Issue:** `databaseID` is defined as *"SHA-256 of the database UUID from the header's public custom data, falling back to the bookmark data hash."*
  * KDBX4 outer headers (`PublicCustomData`) do not normally contain a database UUID (the root/database UUID lives inside the encrypted XML).
  * Falling back to the bookmark data hash breaks when Decision 5 re-creates the Security-Scoped Bookmark after every save—the new bookmark bytes produce a new hash, orphaning the Keychain Touch ID item.
* **Fix:** Assign each enrolled database a stable app-local `UUID` (stored in `UserDefaults` alongside the bookmark) and key the Keychain item by that stable ID.

### 1.2 `SecureArena` Thread-Safety Under Swift 6
* **Reference:** `docs/designs/latchkey.md` lines 418, 422
* **Issue:** `SecureBytes` is marked `@unchecked Sendable` and slices a shared `SecureArena`, while `Argon2KDF` runs in `Task.detached`, `VaultActor` holds decrypted values, and `MainActor` reads them for Reveal/Copy. Without explicit locking on the free list and `wipeAll()`, concurrent allocations/deinitializations will race.
* **Fix:** Protect `SecureArena`'s free list and slab table with `OSAllocatedUnfairLock` (macOS 14+).

### 1.3 Argon2 Version & Memory Clearing in `CArgon2`
* **Reference:** `docs/designs/latchkey.md` lines 408, 446
* **Issue:** `argon2d_hash_raw` / `argon2id_hash_raw` hardcodes `ARGON2_VERSION_NUMBER` (`0x13`) and does not accept a version from the KDBX4 `VariantDictionary`. Additionally, `phc-winner-argon2` does not zero its large `m_cost` working blocks before `free()` unless `ARGON2_FLAG_CLEAR_MEMORY` is set.
* **Fix:** Expose and call `argon2_ctx` in `Argon2KDF.swift` to pass `context.version` from the `VariantDictionary` and set `ARGON2_FLAG_CLEAR_MEMORY` (or explicitly validate `version == 0x13`).

### 1.4 Uncompressed KDBX4 Payloads (`CompressionFlags == 0`)
* **Reference:** `docs/designs/latchkey.md` lines 430, 462
* **Issue:** `KDBX4Header` parses the compression flag, but `KDBX4Reader` / `ZlibCodec` should explicitly branch on `CompressionFlags` (`0` = none, `1` = gzip) rather than unconditionally calling `ZlibCodec`.
* **Fix:** Branch on `CompressionFlags` in `KDBX4Reader` and `KDBX4Writer`.

### 1.5 Composite Key Behavior When Password Is Empty vs. Omitted
* **Reference:** `docs/designs/latchkey.md` line 442
* **Issue:** In KeePass 2.x, entering an empty password `""` hashes `""` with SHA-256 and includes it in the composite key, whereas unlocking with a keyfile *only* (no password) omits the password component entirely.
* **Fix:** Clarify in `CompositeKey.swift` and `UnlockView.swift` whether empty password means `SHA256("")` or omitted, or support keyfile-only unlock explicitly.

---

## 2. Minor Edge Cases & Doc Nits

* **`Right Arrow` shortcut conflict (CUJ 3, line 84):** Binding `Right Arrow` to open the Entry Inspector conflicts with cursor movement while typing in the search field. Scope `Right Arrow` to when the entry list has focus (keeping `⌘I` global to the window).
* **Decision 8 (`rename(2)`) and `NSFileCoordinator` (lines 59, 272, 554):** Confirm in `PersistenceService` that Decision 8's `rename(2)` on NFS/SMB intentionally skips `NSFileCoordinator` (which can stall on network mounts) and relies on the pre-save `mtime`/size/SHA-256 check.
* **Attachment editing scope (lines 466, 500):** `InnerHeader.swift` notes that the writer emits *"the same binaries in the same order."* Explicitly note in `TreeEditor` that Phase 3 does not add or remove binary attachments so attachment IDs in XML stay aligned with the inner header pool.
* **Stale reference (line 374):** *"Entitlements and signing below work for both distribution options in Open Question 2."* Open Question 2 was removed when Decision 10 (Developer ID + notarized) was finalized. Remove the stale reference.
