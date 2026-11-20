# Stage 5: Initial Zoom Out Review

**Target:** `docs/designs/latchkee-phase4.md` (lines 1–557)
**Reviewer:** `egm-zoom-out` (completed)
**Verdict:** Not ready. 1 Blocker, 9 Major, 5 Nit.

Context sufficiency passes. A new reader understands the purpose of the release gates, why three kinds of edit still require KeePassXC, and why a notarized build is needed.

## Blocker

### B1. The fixture plan contradicts the repo's own record of `keepassxc-cli`

- **Where:** Lines 41, 144–146, and 297–306 (item 4). Item 24 and step 4 also depend on it.
- **Problem:** The plan says the KDBX 4 test files can be made with `keepassxc-cli`. `Fixtures/README.md` lines 17–18 say they can't: `keepassxc-cli` 2.8.0 always creates KDBX 3.1 with AES-KDF and has no option to choose another format. It also can't set custom icons, protected custom fields, or the protection flag on attachments.
- **Fix:** Choose one of these:
  - (a) Record a newer CLI version that can make these files, with the exact commands.
  - (b) The owner makes them in the KeePassXC app.
  - (c) Generate the attachment-pool test cases with Latchkee's own writer, and keep one real KeePassXC file for compatibility testing.
- **Also:** Use the same fixture names as the README's "Still needed" rows.

## Major

### M1. There are two Phase 4 designs, and their numbers collide

- **Where:** Line 6, lines 66–114, lines 261–270, and items 1–28.
- **Problem:**
  - `latchkee.md` already has a Phase 4 section (Decisions 13–17, CUJs 6–7, Open Questions 1–3, items 47–55). Some of it contradicts this draft: compaction only after an edit (Alternative 13 here), and attachments in ordinary memory (Alternative 16 here).
  - The two documents use the same numbers for different things: CUJs 6–7, items 1–28, and Question 2.
  - Questions 3 and 5 are mentioned but never listed. Question 5 drives the compaction design.
- **Fix:** Keep one source of truth. Either edit `latchkee.md` in place, or make this draft replace its Phase 4 section, renumber everything, and list Questions 3 and 5 with their answers.

### M2. Installing the compacted document after save adds plumbing that isn't needed

- **Where:** Lines 133–138, line 181, item 20, and item 23.
- **Problem:** Compaction is a pure function and runs on every save, so the next save produces the same output whether or not the compacted copy was installed.
  - Installing it needs a new writer return type. The `KDBX4Writer.write` the plan names doesn't exist; the real function is `serialize`.
  - It also needs the `VaultModel` and editor documents swapped together.
  - The architecture diagram (a separate `PoolCompactor`) and item 20 (compaction inside the writer) disagree.
- **Fix:** `serialize` compacts a local copy and returns `Data` as it does now, with nothing installed afterwards. Note that removed bytes stay in memory until lock.

### M3. Merging duplicates when a file is added duplicates compaction and breaks "always protected"

- **Where:** Lines 131 and 174, and item 19.
- **Problem:** If an added file matches an existing unprotected item from another app, the reused item stays unprotected. That breaks Question 4b and CUJ 6.
- **Fix:**
  - Adding a file always appends a new protected item, and compaction merges duplicates at save.
  - Put the add operation on `InnerHeader` (`addBinary`, as `latchkee.md` item 47 proposed).
  - Use one name: the draft says `Pool.add`, `PoolCompactor`, and `AttachmentPool` for the same thing.

### M4. The custom-field API duplicates methods that already exist

- **Where:** Line 155 and item 9.
- **Problem:**
  - `EntryChanges.setField(_:to: FieldValue)` and `removeField(_:)` already exist, and so does `FieldValue`. Only renaming and name validation are new.
  - The two halves of the draft give different signatures for the same method.
  - Throwing a name error needs a throwing `updateEntry` closure, and that closure doesn't throw today.
- **Fix:** Reuse the existing methods and add `renameField(_:to:)`. State where validation happens: either a closure that throws `TreeEditError`, or a check before the edit is applied.

### M5. Protected attachments are copied into growing arrays on save

- **Where:** Line 54, CUJ 6, and items 1 and 18.
- **Problem:** `InnerHeader.serialize()` builds its output by appending to an array and creates temporary arrays such as `[binary.flags] + binary.data`. `KDBX4Writer` then appends the XML to the payload with `payload += xml`. Each time an array grows, the old buffer is freed without being wiped. Every save would leave copies of protected attachments and the stream key in freed memory.
- **Fix:** Write the save output into one buffer whose size is computed up front, or write into a `SecureBytes` buffer. Otherwise, list this as a known gap.

### M6. The design relies on `SecureArena` and `mlock`, which don't exist

- **Where:** Alternative 15, item 24, and CUJ 6.
- **Problem:** `SecureBytes.swift` says it doesn't call `mlock`, and `SecureArena.wipeAll()` doesn't exist.
- **Fix:**
  - Bring `SecureArena` into scope, or remove every mention of it.
  - Restate the main drawback of Alternative 15 without referring to locked memory.
  - Test wiping by releasing the buffer, for example by checking a weak reference after lock.

### M7. The memory gate measures the wrong process and won't build where it is placed

- **Where:** Lines 44 and 149–151, and item 7.
- **Problem:**
  - `LatchkeeModelTests` doesn't depend on `LatchkeeSearch`, so a test there can't build a `SearchIndex`.
  - The test runner's memory isn't the target. The target is the idle memory of the app itself (SwiftUI, `VaultModel`, the projections).
- **Fix:** A test writes a 5,000-entry fixture to disk. Then measure the running app with `footprint` after unlock and record the number.

### M8. The fuzz harness doesn't fit in CI and doesn't reach the inner stages

- **Where:** Line 42, line 147, and item 6.
- **Problem:**
  - A full open costs about 0.84 s of key derivation, so 10,000 iterations runs far past the 20-minute CI limit.
  - Mutated file bytes fail the checksum check before the inner stages ever see them.
- **Fix:** Decrypt each fixture once, then feed mutated input straight to each stage's parser (as `latchkee.md` item 45 says). Set an iteration count that fits the CI limit.

### M9. The 85% coverage gate has no baseline

- **Where:** Lines 43 and 148, and item 8.
- **Problem:** The Keychain, biometric, hotkey, auto-lock, and bookmark services in `LatchkeeSecurity` are hard to cover on a headless CI runner.
- **Fix:** Measure current coverage first. Then set the gate at the lower of the current number and 85%, or list the excluded files and say why.

## Nit

- **N1.** Group operations should reuse existing code: `moveEntry`, `recordDeletion`, `ensureRecycleBin`, `isInRecycleBin`, and `group(id:)`. For one shared deletion time, `recordDeletion` needs a time parameter. `VaultModel.isInGroup` duplicates `group(id:)`.
- **N2.** The feature section includes code-level detail (`task_info`, environment variables, `notarytool` flags), and the compaction steps are written out three times. Describe compaction once.
- **N3.** A nightly 120-minute macOS run costs a lot. Run it weekly or on manual dispatch instead.
- **N4.** Alternatives 21–22 only restate the non-goals and Decision 10. Fold them into those.
- **N5.** Line 550 says History is trimmed on save. It is trimmed on each edit. Reword to "edit the entry `HistoryMaxItems` more times, then save".
