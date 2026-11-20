# Stage 8: Intermediate Zoom Out Review

**Target:** `docs/designs/latchkee-phase4.md` (lines 1–557, not edited since Stage 5)
**Reviewer:** `egm-zoom-out` (completed)
**Verdict:** Not ready. 1 Blocker, 6 Major, 4 Nit. The reviewer also re-checked the earlier findings and found three of them wrong and two that can be simplified.

**Scope check:** Applying every fix from Stages 5–7 would grow the design in three ways:
- **New features:** a "Remove from all versions" purge and `SecureArena`.
- **Lower-level detail:** buffer preallocation and `spctl` flags in the design text.
- **Two documents to keep in sync:** mapping tables between this draft and `latchkee.md`.

About half of those fixes are needed. Most are one sentence long and belong in the detailed range.

## Blocker

### B1. The `keepassxc-cli` fixture plan can't work (confirms Stage 5 B1 and Stage 7 C-B1)
**Fix:**
- Don't add a new `kxc-rich.kdbx`. Extend the README's planned row `kxc-argon2d-aes-entries.kdbx`, which already has an attachment, a custom icon and History. Add to it a protected custom field, an attachment shared by two entries, and an attachment referenced only from History.
- The owner makes this file in the KeePassXC app. Step 4 can't start until it exists.
- Use the README's file names everywhere.
- Reject Stage 5's option (c): fixtures produced by Latchkee's own writer only test that writer against itself.

## Major

### M1. Alternative 15 was rejected on a false premise; reopen Question 4
- **Problem:** `SecureBytes.swift` lines 6–8 say each buffer is allocated on its own and is not `mlock`ed, and `SecureArena` doesn't exist. So "the memory that can be locked runs out" isn't true: keeping every attachment in `SecureBytes` costs about the same as keeping them in `[UInt8]`.
- **What option (A) costs instead:**
  - a two-case `BinaryContent` type;
  - code that branches on the protection flag;
  - a known gap for unflagged keys;
  - the add-time bug where a reused item stays unprotected.
- **Fix:** Ask the owner again, with the correct premise. If every item lives in `SecureBytes`:
  - `flags` is kept only to write it back;
  - the `.plain` case and the unflagged-key gap disappear;
  - Stage 7 findings C-M5 and C-M6 no longer apply.

### M2. Keep one source of truth instead of mapping tables
**Fix:**
- Edit the Phase 4 section of `latchkee.md` in place, using its existing numbers, and number new items from 56. Add Question 5 there with its answer.
- Reject the mapping table, and reject Stage 7 C-M16's request for a custom-field alternative (Decision 16 is a mechanical choice).
- Keep one line in Decision 15 explaining why "record only the deleted group" was rejected: KeePassXC's `Merger::mergeDeletions`.

### M3. Concealed copy is needed: reuse `copySecret` and don't intercept ⌘C (Stage 7 C-B2, downgraded to Major)
**Fix:**
- The attachment Copy button always calls `PasteboardService.copySecret`, which already exists and is used at `EntryDetailView.swift:139`.
- The text view isn't selectable.
- No new CUJ outcome is needed, because Goal 5's checks already cover it.

### M4. Make "Remove from all versions" a stated limit, not a feature (Stage 7 C-M10)
**Fix:**
- Add a Non-Goal: purging an attachment from History.
- Correct CUJ 7 and line 550: History is trimmed when the same entry is edited again, not on save.
- Soften Alternative 14's rejection reason.

### M5. Use a short Known Limits list, not a Risks table (Stage 7 C-M4, Stage 5 M5, Stage 7 C-M7)
- **Fix:** List these accepted gaps:
  - the displayed `String`;
  - the exported `Data`;
  - unflagged items, unless M1 is adopted;
  - temporary plaintext copies during open and save;
  - removed attachments that stay in History and backups;
  - fixtures that may never be made.
- **Reject preallocated buffers as a design element.** The read path already leaves copies that can't be wiped (`InnerHeader.init(parsing:)` and zlib's growing buffers). Fixing only the write side gains little, and latchkee.md line 368 already describes this protection as best effort.
- **Drop from the list:** locked-memory exhaustion, peak memory at 5–6 times the file size, and CI cost.

### M6. Simplify the gates as well as fixing them
- **Fuzzing:** decrypt each fixture once, then fuzz each stage's input. Drop `nightly.yml`. Run large iteration counts locally.
- **Memory:** generate a 5,000-entry file and measure the app once with `footprint`. Delete `MemoryFootprintTests`.
- **Coverage:** measure the current baseline first.

## Earlier findings that are wrong or need correcting

- **W1. Stage 7 C-M6 is wrong.** There are no slabs because `SecureArena` was never built. Data is wiped on lock because the buffers are released, so test it with a weak reference to the document after lock.
- **W2. Stage 7 C-M7's equality point is already handled.** `SecureBytes` already compares bytes in constant time (`SecureBytes.swift` lines 60–71).
- **W3. Stage 7 C-M13 is only partly right.** Hardened Runtime is already on (`project.yml` line 71), and the `developer-id` export already adds the timestamp. The real fix is to `codesign --timestamp` the disk image and check it with `spctl -a -t open --context context:primary-signature`.
- **W4. Stage 7 C-M5's "mark the reused item protected" is a patch.** Prefer always appending a protected item, or adopt M1.
- **W5. Stage 7 C-M12 asks for too much.** One sentence covers it: the root group and the bin can't be moved or deleted (the bin is emptied instead), a group that contains the bin can't be deleted, and dropping on the bin means delete.

## Confirmed findings and their simplest fixes

- **Stage 5 M2:** don't install the compacted document after saving. `serialize` compacts a local copy.
- **Stage 5 M4:** reuse `setField` and `removeField`, and add only `renameField`.
- **Stage 5 N1:** group operations reuse the existing `TreeEditor` helpers.
- **Stage 7 C-M11:** drop `.atomic` from Export.
- **Stage 6 Major 6:** state the compaction order once ("each entry, then its History") and define equality after renumbering.

## Nit

- **N1.** Move code-level detail out of the feature range, and describe compaction in one place.
- **N2.** Point Alternatives 21–22 to the non-goals they repeat instead of restating them.
- **N3.** Recording which flag KeePassXC writes on attachments is cheap, and matters only if M1 isn't adopted.
- **N4.** The wording and spelling nits are fine, but low value. Don't let them grow the document.
