# Stage 6: Comprehension Test

**Target:** `docs/designs/latchkee-phase4.md` (FeatureRange 1–273, DetailedRange 274–557)
**Reviewer:** `egm-comprehension` (completed)
**Verdict:** No Blockers; the reviewer could paraphrase both ranges. 7 Major, 7 Nit.

### Paraphrase of the feature range (lines 1–273)

**What this proposes:** Five steps, each its own pull request, that make Latchkee able to replace KeePassXC and run outside Xcode.

1. **Release gates.**
   - The inner stream key moves into `SecureBytes`.
   - New `keepassxc-cli` fixtures, plus one "rich" database.
   - A seeded mutation fuzz harness: 10,000 iterations per pull request and 1,000,000 nightly.
   - An 85% coverage gate for Core and Security.
   - Memory for 5,000 entries stays under 50 MB.
2. **Custom fields:** add, rename, change, remove and protect them.
3. **Groups:** create, rename, move and delete them, and empty the Recycle Bin. A permanent delete writes a `DeletedObjects` record for every item underneath, so a KeePassXC merge does not bring them back.
4. **Attachments:** add, remove and export them, and show small UTF-8 files as text.
   - Pool items with flag bit 0 set are held in `SecureBytes`, and every file the user adds gets that flag.
   - Every save rebuilds the pool: it drops unused items, merges duplicates, renumbers in first-use order, and removes references that point to nothing.
   - Files leave the app only through a save panel.
5. **Signed release:** a local `release.sh` produces a signed, notarized and stapled DMG. None of this runs in CI.

**How the existing system works, per this document:**

- Phases 1–3 are merged and the app edits a kept XML node tree.
- The stream key is `[UInt8]`.
- Attachments sit in an inner-header pool in ordinary memory, are referenced by `Value@Ref`, and are written back unchanged.
- Custom fields, groups and attachments are read-only in the UI.
- There is one real KDBX 4 fixture, no fuzzing, and no coverage or memory measurement.
- Builds use Apple Development signing.

### Paraphrase of the detailed range (lines 274–557)

**What this proposes:** 28 file changes grouped by step.

- **Step 1:** changes to `InnerHeader`, `InnerStream`, the writer and the parser so the stream key is held in `SecureBytes`. New fixtures, round-trip tests (missing fixtures count as pending), `MutationFuzzTests`, an opt-in `MemoryFootprintTests`, a coverage gate in `ci.yml`, and a new `nightly.yml`.
- **Step 2:**
  - Custom-field operations on `EntryChanges`, using a `FieldValue` type.
  - A Fields section in the entry editor.
  - `commit` applies renames, then removals, then values.
- **Step 3:** group operations in `TreeEditor`, a `GroupEditorView`, a sidebar context menu with drag and drop, and new `VaultModel` commands with `⇧⌘N`.
- **Step 4:**
  - `BinaryContent`, which is either protected or plain.
  - `AttachmentPool`, with `add` and a pure `compact`.
  - The writer returns the compacted document, and `VaultModel` installs it once the save succeeds.
  - Attachment UI in the editor and in the inspector.
- **Step 5:** release signing in `project.yml`, `release.sh` with `ExportOptions.plist`, and a README. The last item updates `latchkee.md`.

**How the existing system works, per this document:**

- `streamKey` is `[UInt8]`.
- `InnerStream(cipher:key:)` is called from the parser and from the tree writer.
- `EntryChanges` and `updateEntry` already take History snapshots.
- `VaultModel` has `apply` and `commit(_:)`.
- `PersistenceService.save` writes the file.
- `SecureArena.wipeAll()` runs on lock.
- CI runs `swift test`.

## Findings

### Major

1. **Lines 6, 53, 261–270 and 533: the linked parent document says the opposite of this draft, with no warning.**
   - `latchkee.md` already has a Phase 4 section that disagrees with this draft:
     - Its Decision 13 compacts only after an edit, which this draft rejects as Alternative 13.
     - Its Decision 14 keeps attachments in ordinary memory, which this draft rejects as Alternative 16.
     - Its items 47–55 say the same.
     - Its CUJ 7 is "Reorganize Groups", but this draft's CUJ 7 is "Remove an Attachment".
   - PR #25 is never explained.
   - **Fix:** In the header, say this draft supersedes that earlier Phase 4 text, explain PR #25, and list which numbers are reused with new meanings.
2. **Open Question numbering is broken.**
   - Questions 3 and 5 are missing from the list.
   - Question 5 carries the core attachment decision, but its wording, options and answer appear nowhere.
   - "(A)" is never explained.
   - The question numbers also clash with `latchkee.md`'s Open Questions.
   - **Fix:** List every question with its options and the answer chosen, or renumber them.
3. **Lines 280–526: item numbers collide with `latchkee.md`.** Line 6 promises that numbering continues from the parent, but the plan restarts at item 1. A bare "item 21" could mean either document.
   - **Fix:** Number from 56 (or use a "P4-" prefix), and always write "latchkee.md item N" when citing the parent.
4. **Lines 41, 145 and 300–303: the draft never explains how `keepassxc-cli` can make KDBX 4 fixtures.** `Fixtures/README.md` says version 2.8.0 always creates KDBX 3.1. The fixture names also differ from the README.
   - **Fix:** Give the CLI version and the exact commands, or move these fixtures to the owner-made list. Use the same names as the README.
5. **Lines 147 and 316–323: the fuzz mechanism is unclear.**
   - Mutating the whole file fails the HMAC check, so the inner stages are never reached.
   - Running the KDF every iteration is too slow.
   - "Per fixture" could mean per stage or in total.
   - The XML re-parse check from item 45 has been dropped.
   - **Fix:** Say that each fixture is decoded once and the mutated input is fed straight to each stage's parser. Define how iterations are counted, and keep or drop the re-parse check explicitly.
6. **Lines 133–136, 177, 312 and 443: compaction order and round-trip equality are ambiguous.**
   - "Entries, then their History" could mean each entry followed by its own History, or all entries first.
   - An "equal tree" cannot hold after `Ref` values are rewritten and dangling `<Binary>` elements are removed.
   - The Goal 8 note does not cover removing those elements.
   - **Fix:** Name the exact order and compare it with KeePassXC's. Define equality after renumbering. Extend the Goal 8 note.
7. **Line 164: the refused-moves sentence reads as forbidding moves *into* the root group or the bin.**
   - **Fix:** "Refused: moving a group into itself or a descendant; moving the root group; moving the Recycle Bin." Also say whether the bin itself can be deleted.

### Nit

8. One API has several names:
   - `setCustomField` has two signatures.
   - `Pool.add` and `AttachmentPool.add` are the same function.
   - `KDBX4Writer.write` is named instead of `serialize`.
9. The relationship between the new `setCustomField`/`removeCustomField` and the existing `setField`/`removeField` is not stated. "Read-only" is true of the UI only.
10. Several terms are undefined or named differently from `latchkee.md`:
    - `KDBXNode` (`latchkee.md` says `XMLNode`)
    - `VaultModel` (`latchkee.md` says `VaultViewModel`)
    - `apply`, `EntryForm`, `PersistenceService.save`, `project.yml` and `xcodegen` (`latchkee.md` says `.xcodeproj` directly)
11. The draft does not say how an added file gets into `SecureBytes` without first passing through an ordinary `Data` copy. Unlike Export, this path's gap is not stated.
12. Line 550: History is trimmed when an entry is edited, not when the file is saved.
13. Goal 9 says "idle memory", but the test measures the test process.
14. Line 72: "(shown inline)" does not match the option-letter format used for the other answered questions.
