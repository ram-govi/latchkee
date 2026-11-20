# Phase 4 Re-review (2026-11-21)

**Target:** the Phase 4 parts of [`latchkee.md`](../../latchkee.md), after the fixes recorded in [consolidated_review_report.md](consolidated_review_report.md).
**Reviewers (each in a fresh context):**
- `egm-implementation-readiness`: 0 Blockers, 10 Majors, 12 Nits
- `egm-codebase-details`: 6 Blockers, 10 Majors, 8 Nits
- `egm-zoom-out`: 0 Blockers, 7 Majors, 8 Nits

**Verdict: not ready, but close.** The readiness reviewer confirmed that all five earlier blockers are fixed. The new problems come from the revision itself: it describes the existing code wrongly in a few places, and it proposes APIs that would break code that already works. The main session checked R1, R2, R3 and R5 in the code, and the line numbers cited for R4.

## Must fix

| # | Problem | Fix | Found by |
| --- | --- | --- | --- |
| R1 | Item 50 says `setField` will throw when a name breaks the field-name rules. But `addEntry` (`TreeEditor.swift:112–116`), `removeField` (`:31`) and `VaultModel.commit` (`:425–429`) all set the standard names (Title, UserName, Password, URL, Notes) through `setField`, so new entries, and old entries missing Notes, would throw. | Keep `setField` as it is. Check the field-name rules only for custom names, in `renameField` and in the form. `renameField` refuses a standard name, whether renaming from it or to it. | codebase, readiness |
| R2 | Adding files creates several History versions. `addAttachment` calls `updateEntry` itself, so two files plus a field edit make up to three snapshots. A new entry with attachments also gets a History version. | `TreeEditor.appendProtectedBinary(_:) -> Int` adds only the file bytes. `EntryChanges.addAttachment(name:ref:)` adds only the reference. `commit` adds all the bytes first, then makes one `updateEntry` call that applies every change. `addEntry` takes the same changes closure, so a new entry gets no History. | codebase, readiness |
| R3 | `VaultModel.addAttachments` would change `model.editingEntry`, but the open sheet edits its own `@State` copy (`EntryEditorView.swift:57`), so files the model adds never reach the form. Auto-lock already saves the model's out-of-date copy (`VaultModel.swift:564`). | The view reads the files and appends them to its own form, or the sheet is bound to the model's copy. Pick one, and say which copy auto-lock saves. | codebase, readiness |
| R4 | The list of tests that break at each step is wrong. Step 1 breaks `ModelViewTests:12` and `XMLTreeWriterTests:7,30`, and also `KDBX4XMLParserTests:24`. `InnerHeaderTests:54–59` breaks at step 4, not step 1. `SyntheticVault` does not break at all. Step 4 breaks `TreeEditorTests:118`. | Correct item 55. | codebase, readiness |
| R5 | Item 61 adds `attachments: [Attachment]`, but `Entry.attachments: [AttachmentMetadata]` already exists and the inspector already uses it. | Reuse `AttachmentMetadata`; add only `attachmentContent(named:)`. | codebase, readiness |
| R6 | "Every fixture opens with password `test`" is false. The four `kxc-keyfile-*` files need a keyfile, one of them has no password, and the Twofish file must be refused. | Add a table to the tests: fixture → password, keyfile, and expected result. Only fixtures that open take part in the round-trip and fuzz tests. | codebase, readiness |

## Should fix

- **Fuzz harness:**
  - The crash-case file breaks when cases run in parallel. Mark the suite `.serialized`, or write one file per case.
  - Reuse the existing `RealFixture` helper.
  - Write down the rules for generating random XML trees, because the parser sorts attributes and turns empty text into no text.
- **`SecureBytes(count:fill:)`:** make it `public` with a throwing `fill`. Say what happens when a file changes length while it is being read.
- **Known Limits:** add the plaintext copies left while saving: `InnerHeader.serialize`, `payload += xml`, and the zlib deflate buffer.
- **The 448 MiB limit:** say it is measured on the pool after compaction. Give `payloadTooLarge` a message the user sees.
- **Groups:**
  - Dropping on a group inside the bin counts as a delete.
  - "All Entries" stands for the root group.
  - Empty Recycle Bin is disabled when there is no bin.
  - New Group goes into the selected group, or the root when none is selected.
  - Say where `draggingItem` is cleared.
  - Say whether auto-lock saves or discards an open group form.
  - Say whether changing a group's icon removes its custom icon.
- **`release.sh`:** add `-project`, `-archivePath` and `-exportPath`, and capture `spctl` output with `2>&1`. Staple the app as well as the disk image. Add creating the Developer ID provisioning profile and installing the certificate to the README's one-time setup.
- **Generated project files:** `project.yml` edits must also commit the regenerated `Latchkee.xcodeproj` and `Info.plist`, because CI does not run `xcodegen`.
- **Item 57 (5,000-entry database):** build it by opening `kxc-argon2d-aes.kdbx`, replacing the tree, and saving with `KDBX4WriterTests.fastArgon2`. Say what happens when the measured memory is over 50 MB (see Owner decisions).
- **Manual check 12:** "the file shrinks by at least the size of `old.key`" can fail on a correct build. Make `old.key` 256 KiB of random bytes, or check with `keepassxc-cli` instead.
- **Reliability requirement (line 520):** it still promises fixtures from KeePass 2.x, Strongbox and KeePassium; match it to Question 6.
- **Small corrections:**
  - Insert a new `<Binary>` after the existing `<String>` and `<Binary>` elements.
  - Add `duplicateAttachmentName` to `TreeEditError`.
  - Make `Entry.standardKeys` public.
  - Copying a `.plain` attachment wraps its bytes in `SecureBytes` first.
  - "save is unchanged" should read "save installs the in-memory document, not the compacted copy".
  - Name the helper that reads attachment flags.
  - The icon picker shows the same symbol twice in two places.

## Trim (scope reviewer)

- **Remove about 150–200 lines of implementation detail:**
  - the full `jq` command;
  - test line numbers, after R4 is fixed;
  - the eight `release.sh` commands, kept as one sentence saying what they do;
  - the dropped `SecureArena` plan and the replaced item 45.
- **Cut Alternatives 17, 18, 19, 21 and 22:** they repeat Non-Goals or the answers to Questions 4a and 4b.
- **Question 1:** mark it answered by Non-Goal 10.

## Owner decisions

1. **What happens when an added file's name is already used in the entry?** The current text contradicts itself: Decision 14 says the file is renamed with " (2)", but item 50 and its tests refuse it. Options:
   - (A) Refuse it with an error.
   - (B) Rename it with " (2)".
2. **Size limits on added files.** Options:
   - (A) Keep both the 10 MiB warning and the 448 MiB limit when adding.
   - (B) Drop both. The save itself refuses a database it couldn't reopen.
3. **Memory over 50 MB at step 1.** Options:
   - (A) It blocks step 2 until it is fixed.
   - (B) Record the number, open a follow-up, and continue with steps 2–5.

## Outcome (2026-11-21)

**Owner answers:**
- **1 (duplicate attachment name):** (B), rename with " (2)". This is Question 7. The editor form does the renaming, and `TreeEditor` still refuses a duplicate as a safeguard.
- **2 (size limits):** keep the 10 MiB warning. There is no limit when adding a file. Saving refuses a database whose decompressed payload is over 512 MiB, and shows a message. This is Question 2.
- **3 (memory over 50 MB):** (A), block step 2 until it is fixed. This is Question 8 and item 57.

**Fixes applied in `latchkee.md`:**
- **R1:** `setField` is unchanged. Name rules are checked in the form and by `renameField`. Decision 16 and item 50.
- **R2:** `appendProtectedBinary` plus `EntryChanges.addAttachment(name:ref:)`, applied in one `updateEntry` call. `addEntry` takes a changes closure. Items 50 and 53.
- **R3:** the editor sheet binds to `model.editingEntry`, so auto-lock commits the current form. Item 51.
- **R4:** the broken-test lists are corrected. Item 55.
- **R5:** `AttachmentMetadata` is reused. Item 61.
- **R6:** a `FixtureCatalog` gives each fixture's password, keyfile and expected result. Items 48, 49 and 55.
- **"Should fix" items:** all applied, in items 47–60, Decisions 13–17, Known Limits and check 12.
- **"Trim" items:**
  - Alternatives 16–19, 21 and 22 are cut, and the old Alternative 20 is now 16.
  - Items 10 and 45 are reduced to one line each.
  - The `jq` command and the `release.sh` commands are summarized in prose.
  - Test line numbers are removed.

**Choices made while applying (not asked):**
- Auto-lock commits an open form only when Done would be enabled; a form with errors is discarded.
- The app inside the disk image is not stapled separately. Its first launch outside the disk image needs a network connection, which Decision 17 states.
- The fuzz default stays at 2,000 cases per fixture per stage, and is lowered if the CI job would pass 15 minutes.
