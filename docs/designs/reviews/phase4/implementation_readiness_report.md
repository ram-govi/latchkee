# Stage 9: Implementation Readiness Test

**Target:** `docs/designs/latchkee-phase4.md`, DetailedRange (lines 274–557)

## Reviewer Status

| Reviewer | Standard | Status | Blocker / Major / Nit |
| --- | --- | --- | --- |
| `egm-implementation-readiness` | implementation-readiness-standard | completed | 3 / 14 / 8 |
| `egm-codebase-details` | implementation-readiness-standard | completed | 4 / 17 / 8 |
| `egm-style` | none | completed | 0 / 10 / 22 |

**Verdict: FAIL.** Steps 1 and 4 can't be carried out without making design decisions along the way. After merging duplicate findings, 4 Blockers and 20 Majors remain. The *Lenses* line under each finding lists which reviewers reported it.

## Blockers

### R-B1. Item 4: the fixtures can't be made with `keepassxc-cli`
- **Lenses:** all three
- **Problem:**
  - `keepassxc-cli` 2.8.0 can only create KDBX 3.1 files (README lines 17–18).
  - It has no commands for custom icons or protected fields.
  - The plan's file names differ from the README's, and the plan silently drops the keyfile and `kxc-uncompressed` fixtures.
- **Fix:**
  - Choose how each fixture gets made: in the app, or a named CLI version with its exact commands.
  - Use the README's file names.
  - Say whether the keyfile and uncompressed fixtures are in scope.

### R-B2. Item 6: the fuzz harness has no entry points and doesn't say how key derivation is handled
- **Lenses:** implementation readiness, plus Major findings from codebase details and style
- **Problem:**
  - Key derivation takes 0.84 s per run, so the planned iteration count overruns the 20-minute CI limit.
  - A mutated header can ask the key-derivation step for up to 4 TiB of memory (`KDBX4Header.swift:216`).
  - A Swift trap kills the process before it can print the seed.
  - The iteration unit is undefined.
  - The XML round-trip property test is dropped without saying so.
- **Fix:**
  - Call each parsing stage directly: `KDBX4Header(parsing:)`, `KDBX4BlockStream.read` with keys derived once, `ZlibCodec.decompressPayload`, `InnerHeader(parsing:)` and `KDBX4XMLParser.parse`.
  - Never run key derivation on mutated input.
  - Log the fixture, stage and seed *before* each case.
  - Count iterations per fixture and stage.
  - Keep the XML round-trip property.

### R-B3. Items 19 and 21: `EntryChanges.addAttachment` has no path to the attachment pool
- **Lenses:** implementation readiness, codebase details
- **Problem:**
  - `EntryChanges` holds only a node, and the `updateEntry` closure can't throw.
  - `AttachmentPool.add` has nowhere to store the pool.
  - `document` is `private(set)`.
- **Fix:**
  - Add `InnerHeader.addProtectedBinary(_:) -> Int`.
  - Add `TreeEditor.addAttachment(_ id:, name:, bytes:) throws(TreeEditError)`, which adds the bytes to the pool and then calls `updateEntry`.
  - Make the `updateEntry` closure `throws(TreeEditError)`.
  - Use one name throughout.

### R-B4. Item 21: `Entry.attachmentContent(named:)` has no data source
- **Lenses:** codebase details, plus a Major from implementation readiness
- **Problem:** `Vault`, `Group` and `Entry` carry only `binarySizes`.
- **Fix:**
  - Pass `[InnerHeader.Binary]` down through `Vault` → `Group` → `Entry`, or add `Vault.attachmentContent(entry:name:)`.
  - Add `Group.swift` to the file list.

## Major

1. **The `SecureArena.wipeAll()` that item 24 relies on doesn't exist.**
   - **Lenses:** both code reviewers
   - **Fix:** Test that no strong reference to the protected bytes survives `lock()` (use a weak reference or a deinit hook). The existing `deinit` already wipes the bytes.
2. **Item 9 duplicates the existing `setField` and `removeField` and can't throw.**
   - **Lenses:** both code reviewers
   - The plan uses three different signatures for this API.
   - **Fix:** Reuse the existing methods and add only `renameCustomField`. Make the closure throwing.
3. **Item 11's commit order is wrong.**
   - **Lenses:** implementation readiness
   - Removing A while renaming B to A, or swapping two names, collides.
   - **Fix:** Apply removals, then renames, then values. Reject swaps.
   - Also define:
     - whether setting an existing field updates it or is refused;
     - whether names are trimmed and matched case-sensitively;
     - the error message shown.
4. **`KDBX4Writer.write` doesn't exist (the function is `serialize`).**
   - **Lenses:** both code reviewers
   - **Fix:** Specify the new signature. Say that `save` installs the compacted document, while `writeRecoveryCopy` and `saveCopy` discard it, or install nothing at all (Stage 5 M2).
5. **Item 2: Salsa20 isn't implemented, and ChaCha20 keeps a copy of the key in `state` that is never wiped.**
   - **Lenses:** both code reviewers
   - **Fix:** Say that Salsa20 stays unsupported. Add a `ChaCha20.wipe()`, and do the hashing inside `withUnsafeBytes`. Alternatively, record the copy as a known limitation.
6. **Test files that the plan's changes will break are missing from the file list.**
   - **Lenses:** codebase details
   - The files are `ModelViewTests` (`SyntheticVault`), `KDBX4XMLParserTests:24`, `XMLTreeWriterTests:7,30`, `InnerHeaderTests:54–59` and `KDBX4WriterTests:32`.
7. **Item 5: the round-trip equality check breaks once step 4 lands.**
   - **Lenses:** implementation readiness, style
   - **Fix:** Compare the trees while ignoring `Value@Ref`, and compare each attachment's bytes separately. Mark missing fixtures with `.enabled(if:)` or `withKnownIssue`.
8. **Item 7: `LatchkeeModelTests` can't build a `SearchIndex`.**
   - **Lenses:** both code reviewers
   - **Fix:** Move the test, or change `Package.swift`. Name the database the test generates. Stage 8 suggests measuring the app with `footprint` instead.
9. **Item 8: the coverage step won't run in the current CI.**
   - **Lenses:** both code reviewers
   - **Fix:**
     - Pass `--enable-code-coverage` to both the build and the test steps.
     - Read the report from `swift test --show-codecov-path`.
     - Specify the exact `jq` filter.
     - Measure the current baseline first.
10. **Item 13: group edge cases are undecided.**
    - **Lenses:** both code reviewers, style
    - Undecided cases:
      - deleting the bin itself;
      - deleting a group that contains the bin;
      - dropping onto the bin;
      - adding a group inside the bin;
      - where `PreviousParentGroup` goes in a `<Group>`;
      - moving a group to its current parent;
      - `Meta` references to deleted groups;
      - actions on the root group.
    - The plan also never says when a delete is permanent.
    - `isInRecycleBin` checks only the direct parent. Move `VaultModel.isInGroup` into `TreeEditor`.
11. **Item 13: `recordDeletion` calls `now()` each time.**
    - **Lenses:** codebase details
    - **Fix:** Add a `time:` parameter, and reuse `newTimes` and the group child elements already used by `ensureRecycleBin`.
12. **Item 15: the drag payload is ambiguous, and refused drops can't be un-highlighted.**
    - **Lenses:** both code reviewers
    - **Fix:** Use a transferable value that carries the kind (entry or group), or keep a `draggingItem` in `VaultModel` and check `canDrop(on:)`.
13. **Item 16: only New Group gets a menu command, and an open group sheet is ignored by the quit and auto-lock prompts.**
    - **Lenses:** all three
    - **Fix:** List the menu items and when each is enabled. Say whether Delete applies to groups. Handle `editingGroup` the same way as `editingEntry`.
14. **Item 22: undecided file handling.**
    - **Lenses:** implementation readiness, codebase details
    - Undecided:
      - how to read a file into `SecureBytes` without leaving a `Data` copy (read it in chunks with `FileHandle`);
      - what happens when an attachment name is already taken;
      - what the warning looks like.
    - Also check whether `PersistenceService.saveCopy` can be reused for Export.
15. **No limit on attachment size.**
    - **Lenses:** codebase details
    - The inflate limit is 512 MiB, and `Int32(value.count)` traps above 2 GiB. With no limit, the app can save a file it can't reopen.
    - **Fix:** Refuse an add when the pool would exceed the limit.
16. **Item 25: version settings don't reach the app.**
    - **Lenses:** both code reviewers
    - `project.yml` hard-codes `CFBundleShortVersionString` and `CFBundleVersion`.
    - **Fix:** Use `$(MARKETING_VERSION)` and `$(CURRENT_PROJECT_VERSION)`, add an xcodegen `configs: Release:` block, and name the provisioning profile.
17. **Item 26: the release script is missing pieces, and the disk image is unsigned.**
    - **Lenses:** both code reviewers
    - **Fix:**
      - Add the manual-signing keys to `ExportOptions.plist`.
      - Run `codesign --timestamp` on the disk image.
      - Spell out the full `hdiutil` command.
      - Check with `spctl -a -t open --context context:primary-signature`.
      - Add `CODE_SIGNING_ALLOWED=NO` to the per-step build check.
18. **The interop tests are undefined.**
    - **Lenses:** codebase details
    - Today's `InteropOutputTests` only writes files. Either run `keepassxc-cli` from the tests (give its path and how its output is parsed) or keep these checks manual.
19. **Item 18: the plan says bytes are copied "straight" into `SecureBytes`, but they aren't.**
    - **Lenses:** codebase details
    - `ByteReader.read` and `dropFirst` both create arrays. Wipe them, or add a method that reads directly into `SecureBytes`.
20. **Writing that blocks implementation.**
    - **Lenses:** style
    - "4.1" could mean KDBX 4.1 or step 4.1. Write "KDBX 4.1".
    - Question 5 doesn't exist in the draft.
    - "Missing" and "pending" are used for the same state.
    - Test descriptions are noun fragments, not assertions.
    - Size units mix decimal and binary (KB/MB vs. KiB/MiB).
    - Item 28 lists only some of the `latchkee.md` sections that need updating.

## Nits (grouped)

- **Names and signatures:**
  - The parser is `init(parsing:)`, not `parse`.
  - Write `[InnerHeader.Binary]`, not `[Binary]`.
  - `KeePassIcon.symbols` is `private`; add `KeePassIcon.swift` to the file list.
  - Give the full test paths.
- **Missing tests:**
  - adding and updating a group;
  - deleting a group to the bin;
  - adding identical content twice;
  - a duplicate attachment name;
  - History keeping its reference after a remove;
  - the rule for showing attachment text (64 KB, UTF-8).
- **The nightly fuzz job:** name the command and the cron schedule, and check that it fits within 120 minutes.
- **Manual checks without a pass condition:** lines 548, 550 and 553.
- **Wording:**
  - SHA-512 vs. SHA-256: say which is used for which.
  - "Step" capitalization varies.
  - "and Times" is unclear.
  - The README's contents differ between items 26 and 27.
  - Open Questions 2, 6 and 7 are listed as open, but the plan already treats them as answered.
