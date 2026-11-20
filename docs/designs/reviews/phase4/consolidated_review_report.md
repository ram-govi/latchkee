# Consolidated Review: Latchkee Phase 4

**Target:** [`docs/designs/latchkee-phase4.md`](../../latchkee-phase4.md) (557 lines; FeatureRange 1–273, DetailedRange 274–557)
**Mode:** Consolidated, all rubrics (Stages 5–9, run in order without stopping)
**Context given to reviewers:** `latchkee.md`, `InnerHeader.swift`, `KDBX4Writer.swift`, `TreeEditor.swift`, `Fixtures/README.md`
**Verdict:** **Not ready.** Five blockers must be fixed, and one owner decision needs reconsidering, before any Phase 4 code is written.

## Stage reports

| Stage | Report | Reviewers | Blocker / Major / Nit |
| --- | --- | --- | --- |
| 5 Initial Zoom Out | [zoom_out_report.md](zoom_out_report.md) | zoom-out | 1 / 9 / 5 |
| 6 Comprehension | [comprehension_report.md](comprehension_report.md) | comprehension | 0 / 7 / 7 |
| 7 Critic | [critic_report.md](critic_report.md) | design, structural, style | 2 / 16 / grouped |
| 8 Intermediate Zoom Out | [intermediate_zoom_out_report.md](intermediate_zoom_out_report.md) | zoom-out | 1 / 6 / 4, plus 5 corrections to earlier findings |
| 9 Implementation Readiness | [implementation_readiness_report.md](implementation_readiness_report.md) | implementation readiness, codebase details, style | 4 / 20 / grouped |

All 9 reviewer runs completed; none failed or had to be retried.

## Owner decision to reconsider

**Question 4 (which attachments go in `SecureBytes`) was answered on a false premise.** When the drafting session presented the options, it described Alternative 15 (put every attachment in `SecureBytes`) as using up locked memory. In fact, `SecureBytes` doesn't lock memory with `mlock`, and `SecureArena` was never built (`SecureBytes.swift` lines 6–8). So holding every attachment in `SecureBytes` costs about the same as holding them in `[UInt8]`.

Choosing "all attachments" instead of "flagged only" would remove all of the following:
- the two-case `BinaryContent` type;
- the gap where an unprotected key from another client isn't wiped;
- the bug where adding a file reuses an existing unprotected item (finding A5);
- the slab-size question (A9).

**Outcome (2026-11-20):** The owner was asked again with the correct facts and kept (A): flagged items and every added file go in `SecureBytes`. The design now:
- states the correction;
- fixes Alternative 15's reason for rejecting holding every attachment in `SecureBytes`;
- makes adding a file always append a new protected item.

A4's "no add-time hash check" is therefore applied. A9 (remove `SecureArena`) still stands.

## Prioritized actions

### 🔴 Blockers

| # | Action | Source findings |
| --- | --- | --- |
| A1 | **Fixtures.** `keepassxc-cli` 2.8.0 only creates KDBX 3.1 files, so the planned KDBX 4 test files can't be made with it.<br>• The owner makes them in the KeePassXC app.<br>• Extend the README's planned `kxc-argon2d-aes-entries.kdbx` row (don't add a new `kxc-rich`) with: a protected field, an attachment shared by two entries, and an attachment referenced only from History.<br>• Use the README's file names.<br>• Say whether the keyfile and uncompressed fixtures are in scope.<br>• Step 4 can't start until this file exists. | 5-B1, 6-M4, 7-C-B1, 8-B1, 9-R-B1 |
| A2 | **Copying attachment text bypasses the concealed clipboard (Goal 5).**<br>• The Copy button calls `PasteboardService.copySecret`.<br>• The text view isn't selectable.<br>Stage 8 rates this Major; it is kept as a blocker here because it weakens a security guarantee from Phase 1. | 7-C-B2, 8-M3, 9 nit |
| A3 | **Fuzz harness.**<br>• Decrypt each fixture once; never run the key derivation step on mutated input.<br>• Call each parsing stage directly (header, block stream with fixed keys, zlib, inner header, XML).<br>• Log fixture, stage and seed before each case.<br>• Count iterations per fixture and stage, and fit them in the 20-minute CI limit.<br>• Keep the XML round-trip property.<br>• Drop the nightly 1,000,000-iteration job and run big counts locally. | 5-M8, 6-M5, 7-C-M8, 8-M6, 9-R-B2 |
| A4 | **Attachment pool API.**<br>• Adding: `InnerHeader.addProtectedBinary(_:) -> Int`, which always appends a new protected item and doesn't check the hash at add time.<br>• `TreeEditor.addAttachment(...) throws(TreeEditError)` adds to the pool and then calls `updateEntry`.<br>• The `updateEntry` closure becomes `throws(TreeEditError)`.<br>• Use one name throughout (`Pool`, `PoolCompactor` and `AttachmentPool` are currently all used). | 5-M3, 7-C-M5, 7-C-M15, 8-W4, 9-R-B3 |
| A5 | **Model access to attachment bytes.** Pass `[InnerHeader.Binary]` down through `Vault` → `Group` → `Entry` in place of `binarySizes`, and add `Group.swift` to the file list. | 9-R-B4 |

### 🟡 Major

| # | Action | Source findings |
| --- | --- | --- |
| A6 | **One source of truth.**<br>• Edit the Phase 4 section of `latchkee.md` in place, keeping its numbering.<br>• Number new plan items from 56 onward.<br>• Add Question 5 (cleanup on every save) and its answer.<br>• Mark answered questions as answered, and state each answer in words.<br>• Don't add a mapping table.<br>• List every `latchkee.md` section that changes. | 5-M1, 6-M1–M3, 7-C-M1–M3, 7-C-M14, 8-M2, 9 style |
| A7 | **Save path.**<br>• `KDBX4Writer.serialize` (not `write`) compacts a local copy and returns `Data`, as it does now.<br>• Nothing is installed after the save.<br>• Recovery copies and Save as Copy are unaffected.<br>• Drop the "install after success" step from items 20 and 23. | 5-M2, 6 nit, 9-M4 |
| A8 | **Stream key and serialization.**<br>• Item 2: Salsa20 stays unsupported.<br>• Add a ChaCha20 wipe, or list its key copy as a known limit.<br>• Generate the new key directly into `SecureBytes`.<br>• Don't design pre-allocated buffers (Stage 8): list leftover copies during open and save as a known limit. | 5-M5, 7-C-M7, 8-M5, 9-M5, 9-M19 |
| A9 | **Remove `SecureArena`/`mlock` from the design.** Test the wipe on lock with a weak reference to the protected bytes after `lock()`. | 5-M6, 7-C-M6 (shown wrong in 8-W1), 9-M1 |
| A10 | **Known Limits list** in the feature range. Short bullets:<br>• the text shown for an attachment, as a `String`;<br>• the exported `Data`;<br>• leftover copies during open and save;<br>• removed attachments still in History and backups;<br>• fixtures that may never be made.<br>Not a full risks table. | 7-C-M4, 8-M5 |
| A11 | **Removing a secret attachment.**<br>• Add a Non-Goal: no purging from History.<br>• Correct CUJ 7 and line 550: History is trimmed when the entry is edited, not on save.<br>• Soften Alternative 14. | 7-C-M10, 8-M4, 5-N5, 6-N12 |
| A12 | **Export.** Drop `.atomic` and write straight to the URL the user chose (or reuse `PersistenceService.saveCopy` and state the temporary file). Make Goal 12 measurable. | 7-C-M11, 9-M14 |
| A13 | **Memory gate.** Generate a 5,000-entry file, measure the app once with `footprint` after unlock, and record the number. Delete `MemoryFootprintTests`. | 5-M7, 6-N13, 7-C-M9, 8-M6, 9-M8 |
| A14 | **Coverage gate.**<br>• Pass `--enable-code-coverage` to both the build and the test steps.<br>• Read the report from `--show-codecov-path` with a stated `jq` filter.<br>• Measure the baseline first; gate at the lower of the baseline and 85%. | 5-M9, 7 nit, 9-M9 |
| A15 | **Custom fields.**<br>• Reuse `setField` and `removeField`; add only `renameCustomField`.<br>• Commit order: removals, then renames, then values. Reject name swaps.<br>• Say whether names are trimmed and case-sensitive. | 5-M4, 6-N9, 9-M2, 9-M3 |
| A16 | **Group rules, in one sentence plus tests.**<br>• The root group and the bin can't be moved or deleted; the bin is emptied instead.<br>• A group that contains the bin can't be deleted.<br>• Dropping on the bin deletes.<br>• A delete is permanent when the item is already in the bin or the bin is disabled.<br>• Reuse the existing `TreeEditor` helpers; `recordDeletion` gains a `time:` parameter.<br>• Move the check for "inside the bin" into `TreeEditor`.<br>Also decide: where `PreviousParentGroup` goes in a group, and what happens to `Meta` group references. | 5-N1, 6-M7, 7-C-M12, 8-W5, 9-M10, 9-M11 |
| A17 | **Group UI.**<br>• Drag payload: a transferable type that carries the kind (entry or group).<br>• Menu items for every group command, with their enabled rules.<br>• `editingGroup` is handled like `editingEntry` in the quit and auto-lock prompts. | 9-M12, 9-M13 |
| A18 | **Attachment input.**<br>• Read files into `SecureBytes` in chunks.<br>• Rule for a duplicate attachment name.<br>• Form of the size warning.<br>• Refuse an add that would push the pool past the 512 MiB inflate limit.<br>• Use KiB/MiB units. | 9-M14, 9-M15, 9 style |
| A19 | **Release.**<br>• Fill in `CFBundleShortVersionString` and `CFBundleVersion` from build settings.<br>• Use an xcodegen `configs: Release:` block and name the provisioning profile.<br>• Add the manual-signing keys to `ExportOptions`.<br>• Run `codesign --timestamp` on the disk image.<br>• Check with `spctl -t open --context context:primary-signature`.<br>• Add `CODE_SIGNING_ALLOWED=NO` to the check run at each step.<br>Hardened Runtime is already on. | 7-C-M13 (corrected by 8-W3), 9-M16, 9-M17 |
| A20 | **Tests.**<br>• List the test files that break: `ModelViewTests` (`SyntheticVault`), `KDBX4XMLParserTests`, `XMLTreeWriterTests`, `InnerHeaderTests`, `KDBX4WriterTests`.<br>• Round-trip equality ignores `Value@Ref` and compares attachment bytes.<br>• Define whether the interop tests run `keepassxc-cli` or stay manual.<br>• Write each test entry as a checkable sentence.<br>• State the compaction order once ("each entry, then its History"). | 6-M6, 9-M6, 9-M7, 9-M18, 9 style |
| A21 | **Decision 15 alternative.** One line: "record only the deleted group" was rejected because of `Merger::mergeDeletions`. Decision 16 is mechanical and needs no alternative. | 7-C-M16, 8-M2 |

### 🟢 Nits (apply when editing; don't let them grow the document)

- **Detail:** move code-level detail (`task_info`, environment variables, `notarytool` flags) out of the feature range.
- **Repetition:** describe compaction once instead of three times.
- **Alternatives 19, 21–22:** link them to the Non-Goals they repeat.
- **Consistency:**
  - Write "KDBX 4.1" when the format version is meant.
  - Use one format for Goals and CUJs.
  - Order CUJs by step.
  - Use American spelling.
- **Vague wording:** "about ten", "costs nothing", "the commit count" (say `git rev-list --count HEAD`), "finishes the app".
- **Manual checks without a pass condition:** lines 548, 550 and 553.
- **Small code corrections:**
  - The parser is `init(parsing:)`.
  - `KeePassIcon.symbols` is private.
  - Write `[InnerHeader.Binary]`.

## Findings shown to be wrong, and not to be acted on

| Finding | Why it's wrong (Stage 8) |
| --- | --- |
| 7-C-M6 "specify how items larger than a slab are allocated" | No slabs exist; `SecureArena` was never built. |
| 7-C-M7 "define equality as a byte comparison" | `SecureBytes` already compares bytes in constant time. |
| 7-C-M13 "turn on Hardened Runtime" | It is already on (`project.yml:71`). Only the disk image signing and the `spctl` check are needed. |
| 7-C-M5 "mark the reused item protected" | A patch over a design flaw. Always append a new protected item instead (A4), or adopt A9 together with the Question 4 change. |
| 5 option (c) "generate fixtures with Latchkee's own writer" | The writer would only be tested against itself; Goal 8 needs real client output. |

## Traceability matrix

| Raw finding | Action |
| --- | --- |
| 5-B1, 6-M4, 7-C-B1, 8-B1, 9-R-B1 | A1 |
| 7-C-B2, 8-M3 | A2 |
| 5-M8, 6-M5, 7-C-M8, 8-M6 (fuzz), 9-R-B2 | A3 |
| 5-M3, 7-C-M5, 7-C-M15, 8-W4, 9-R-B3 | A4 |
| 9-R-B4 | A5 |
| 5-M1, 6-M1, 6-M2, 6-M3, 7-C-M1, 7-C-M2, 7-C-M3, 7-C-M14, 8-M2 | A6 |
| 5-M2, 9-M4 | A7 |
| 5-M5, 7-C-M7, 9-M5, 9-M19 | A8 |
| 5-M6, 7-C-M6, 8-W1, 9-M1 | A9 |
| 7-C-M4, 8-M5 | A10 |
| 7-C-M10, 8-M4, 5-N5, 6-N12 | A11 |
| 7-C-M11, 9-M14 (export part) | A12 |
| 5-M7, 6-N13, 7-C-M9, 8-M6 (memory), 9-M8 | A13 |
| 5-M9, 9-M9 | A14 |
| 5-M4, 6-N9, 9-M2, 9-M3 | A15 |
| 5-N1, 6-M7, 7-C-M12, 8-W5, 9-M10, 9-M11 | A16 |
| 9-M12, 9-M13 | A17 |
| 9-M14 (input part), 9-M15 | A18 |
| 7-C-M13, 8-W3, 9-M16, 9-M17 | A19 |
| 6-M6, 9-M6, 9-M7, 9-M18, 9-M20 | A20 |
| 7-C-M16 | A21 |
| 8-M1 | Question 4 reconsideration |

## Applied (2026-11-21)

All actions were applied by editing the Phase 4 parts of [`latchkee.md`](../../latchkee.md) in place (A6). [`latchkee-phase4.md`](../../latchkee-phase4.md) is now a pointer to it.

| Action | Where in `latchkee.md` |
| --- | --- |
| A1 Fixtures | Item 48 (owner makes them in the KeePassXC app; extends `kxc-argon2d-aes-entries.kdbx`; keyfile and uncompressed files in scope; step 4 waits for the file); Question 6 |
| A2 Concealed copy | Decision 14 (Inline text), item 51 |
| A3 Fuzz harness | Item 49 (stages called directly, keys derived once, case written to disk first, count per fixture per stage, XML property kept, no nightly job); item 45 marked replaced |
| A4 Pool API | Decision 13; items 47 (`addProtectedBinary`) and 50 (`TreeEditor.addAttachment`, throwing `updateEntry` closure); one type name, `AttachmentCompactor` (item 58) |
| A5 Model access | Item 61 (`[InnerHeader.Binary]` through `Vault` → `Group` → `Entry`) |
| A6 One source | Phase 4 edited in place; Questions 4 and 5 recorded as answered; new items numbered 56–63; item 63 names the sections that change |
| A7 Save path | Decision 13 and item 59 (`serialize` compacts a local copy; nothing installed) |
| A8 Stream key | Item 47 (Salsa20 stays unsupported; `ChaCha20.wipe()`; `readSecure`); item 59 (key generated into `SecureBytes`); Known Limits for leftover copies |
| A9 No `SecureArena` | Items 9 and 10, Security & Privacy, Technical Plan text; wipe test in item 55 uses a weak reference |
| A10 Known Limits | New section after Non-Goals |
| A11 Removing a secret | Non-Goal 11, CUJ 8, Alternative 14, check 12 |
| A12 Export | Decision 14 (no `.atomic`), Goal 12 made checkable, Known Limits, check 11 |
| A13 Memory | Item 57 (`footprint` on the app), Goal 9, Performance & Latency |
| A14 Coverage | Item 56 (`--enable-code-coverage` on build and test, `--show-codecov-path`, `jq` filter, baseline first) |
| A15 Custom fields | Decision 16, items 50, 51, 53 |
| A16 Group rules | Decision 15 (including `PreviousParentGroup` placement and `Meta` references), item 50, tests in item 55 |
| A17 Group UI | Items 52 (`VaultItemRef`, `draggingItem`) and 53 (menus, `editingGroup`) |
| A18 Attachment input | Decision 14 (chunked read, duplicate names, warning line, 448 MiB cap, writer refuses over 512 MiB) |
| A19 Release | Decision 17, item 54, Verification build line (`CODE_SIGNING_ALLOWED=NO`) |
| A20 Tests | Items 55 and 62; interop checks stay manual with pass conditions (checks 10–13) |
| A21 Decision 15 alternative | Decision 15, "Rejected alternative" |
| Nits | "KDBX 4.1" vs. "step N", KiB/MiB units, compaction described once, Alternatives 19 and 21–22 point to Non-Goals, pass conditions on every manual check, `git rev-list --count HEAD` |

Decisions made while applying (mechanical, not owner choices): the 448 MiB pool cap derived from the 512 MiB reader limit; " (2)" renaming for duplicate attachment names; field names trimmed and case-sensitive; the all-zero UUID for `Meta` references to deleted groups; the provisioning profile name "Latchkee Developer ID"; the fuzz default of 2,000 cases per fixture per stage.
