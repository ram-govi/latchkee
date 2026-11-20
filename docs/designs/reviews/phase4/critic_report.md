# Stage 7: Critic Review

**Target:** `docs/designs/latchkee-phase4.md`, FeatureRange (lines 1–273)

## Reviewer Status

| Reviewer | Standard | Status | Blocker / Major / Nit |
| --- | --- | --- | --- |
| `egm-design` | feature-spec-standard | completed | 2 / 10 / 5 |
| `egm-structural` | feature-spec-standard | completed | 0 / 5 / 9 |
| `egm-style` | none | completed | 0 / 8 / 14 |

**Verdict:** Does not pass. Merging duplicate findings leaves 2 Blockers, 15 Majors and 10 grouped Nits. Lenses that reported the same finding are listed together.

## Blockers

### C-B1. The fixture plan relies on a `keepassxc-cli` feature that the repo says doesn't exist
- **Lenses:** design (all three lenses, Stage 5 and Stage 6 also reported it)
- **Lines:** 27, 41, 69, 144–146.
- **Problem:** `Fixtures/README.md` lines 17–18 say `keepassxc-cli` 2.8.0 can only create KDBX 3.1 files. So the set of "fixtures that can be made with `keepassxc-cli`" may be empty, and the rich test database can't be built that way.
  - The Step 4 attachment-pool work depends on that database. Without it, that code is never tested against a real file, which is the very gap the Problem section names.
- **Fix:**
  - Name the KeePassXC version and the exact commands that produce these files, or have the owner make them in the KeePassXC app.
  - Make the rich attachment database a hard condition for starting Step 4.
  - Turn Goal 9's fixture bullet into an explicit list of files.
  - Use the same file names as the README.

### C-B2. Copying attachment text gets around the concealed-clipboard rule
- **Lenses:** design
- **Lines:** 72, 85, 183.
- **Problem:** The inline text view is selectable and has a Copy button, including for protected attachments such as a `.pem` private key. Neither the button nor ⌘C on the selection goes through `PasteboardService.copySecret`. So clipboard-history tools can record the key, Universal Clipboard can send it to other devices, and nothing clears it after 30 seconds (Goal 5).
- **Fix:**
  - Copy on a protected attachment uses `copySecret`.
  - Protected text can't be selected, or the copy command is intercepted.
  - Add a CUJ 6 outcome: Maccy and Raycast don't record the copied text, and it clears after 30 seconds.

## Major

### C-M1. The relationship to `latchkee.md` is wrong, and the numbers collide
- **Lenses:** structural, style, design (Stages 5 and 6 also reported it)
- **Lines:** 6, 66–114, 261–270.
- **Problem:**
  - Line 6 says `latchkee.md` holds Decisions 1–12, CUJs 1–5 and items 1–46. It actually already has a Phase 4 section: Decisions 13–17, CUJs 6–7, Open Questions 1–3 and items 47–55, and that section contradicts this draft.
  - This draft reuses those numbers with different meanings.
  - It never says what PR #25 is.
- **Fix:**
  - Rewrite line 6 to say this draft replaces the Phase 4 text in `latchkee.md`, and link PR #25.
  - Renumber, or add a table mapping old numbers to new ones.
  - List every section of `latchkee.md` that needs updating: Decisions 13–17, Goal 8, items 47, 49, 54 and 55, the Open Questions, and verification step 12.

### C-M2. Question 5 is cited but never listed, the question numbers have gaps, and answered questions are mixed in with open ones
- **Lenses:** structural, style, design
- **Lines:** 53, 66–74, 97, 133, 176, 201, 207.
- **Problem:** Question 5, the cleanup rule the whole attachment design depends on, is cited six times but isn't in the list. Question 3 is missing too. "(A)" is never explained, and Question 4b is listed before 4a.
- **Fix:**
  - Split the list into Open Questions and Resolved Questions.
  - Add Question 5 with its answer.
  - Renumber, and state each answer in words instead of "(A)".

### C-M3. Decisions appear only as one-line labels at the end
- **Lenses:** structural, style
- **Lines:** 53, 261–270.
- **Problem:** The body cites "Question N, answered" where it should cite "Decision N". Goal 12 contains decision content: the cleanup rule and the note for Goal 8. Decisions 15–17 are just noun phrases.
- **Fix:**
  - Move the Decisions section to right after Open Questions, as `latchkee.md` does.
  - State each decision in full.
  - Cite decisions by number throughout.
  - Move the cleanup rule out of Goal 12 and into Decision 13.

### C-M4. There's no Risks & Limits section, which the standard requires
- **Lenses:** structural, design
- **Problem:** The risks are scattered across Questions 4 and 4a, CUJ 7 and Step 4, and several are missing entirely:
  - Copies that can't be wiped: the displayed `String`, the exported `Data`, temporary buffers in the writer, and zlib's buffers.
  - Attachments saved without the protected mark.
  - Running out of locked memory.
  - Cleanup dropping data that another app still uses.
  - The KeePassXC merge behavior, with no version pinned.
  - Peak memory during a save, roughly 5–6 times the size of the attachments.
  - CI cost.
  - Test databases that may never be made.
- **Fix:** Add a "Risks & Limits" table with columns for risk, impact, mitigation or accepted gap, and where it's tested.

### C-M5. Adding a file can reuse an unprotected item
- **Lenses:** design (Stage 5 also reported it)
- **Lines:** 71, 131, 174.
- **Problem:** The add step reuses an existing item with the same SHA-256. If another app saved that item without the protected mark, the file you just added stays in ordinary memory until the next save. That breaks Question 4b.
- **Fix:** Either always append a new protected item and let cleanup merge duplicates at save (Stage 5's fix), or mark the reused item protected immediately.

### C-M6. Large protected items and `SecureBytes`
- **Lenses:** design
- **Lines:** 70–71, 126, 173, 184, 213–217.
- **Problem:**
  - The draft doesn't say how an item larger than one memory slab is allocated, or what happens when locking memory fails.
  - Alternative 15 was rejected because locked memory runs out, but the chosen design has the same exposure.
  - It hasn't been checked which mark KeePassXC actually writes on attachments. If KeePassXC marks all of them, the cost argument against Alternative 15 falls apart.
  - Stage 5 adds that `SecureArena` and `mlock` don't exist in the code today.
- **Fix:**
  - Specify how large items are allocated, or remove the mentions of locked memory.
  - Record in `Fixtures/README.md` which mark KeePassXC writes, and recheck Alternative 15 against that.

### C-M7. The writer still leaves plain copies of the key and of protected data
- **Lenses:** design (Stage 5 also reported it)
- **Lines:** 40, 124, 137, 143.
- **Problem:**
  - `KDBX4Writer` creates the new key with `randomBytes(64)` as an ordinary `[UInt8]`.
  - `InnerHeader.serialize()` uses `+`, which makes temporary arrays that are never wiped. After Step 4, every protected attachment goes through those too.
  - Holding the key in `SecureBytes` changes how `InnerHeader`'s `Equatable` comparison behaves.
- **Fix:**
  - In Step 1, generate the key straight into `SecureBytes`.
  - Serialize into one buffer allocated up front and wiped afterwards.
  - Define equality as a byte comparison.
  - List the zlib copies as a known limitation.

### C-M8. The fuzz plan doesn't fit in CI
- **Lenses:** design (Stages 5 and 6 also reported it)
- **Lines:** 42, 147.
- **Problem:**
  - About 0.84 s of key derivation per run makes 10,000 runs take hours.
  - Mutating the encrypted file mostly just tests the HMAC check.
  - The plan conflicts with the `LatchkeeFuzz` scheme named in `latchkee.md`.
- **Fix:**
  - Derive the key once per fixture.
  - Fuzz each stage's own decrypted input.
  - Set a time budget for each pull request.
  - Make the plan match `latchkee.md`.

### C-M9. The memory check measures the test runner, not the app
- **Lenses:** design (Stages 5 and 6 also reported it)
- **Lines:** 44, 149–151.
- **Fix:** Measure the Release build of the app after unlock with `footprint` or Instruments. Record the machine, macOS version and build, and keep the test-process figure only as a regression signal.

### C-M10. A removed secret attachment stays in the file indefinitely, with no way to purge it
- **Lenses:** design (also the structural and style notes on CUJ 7)
- **Lines:** 90–98, 207–211.
- **Problem:** History is trimmed only when that same entry is edited again, so a removed private key can stay in the file indefinitely. It also stays in the 10 local backups and in cloud version history.
- **Fix:** Add "Remove from all versions" or "Clear history", or move this to a non-goal. In every case, note that backups and cloud versions keep it.

### C-M11. Atomic export may leave a decrypted temporary file
- **Lenses:** design, style
- **Lines:** 54, 86, 182.
- **Problem:** `Data.write(.atomic)` writes a temporary file first, so a crash can leave plaintext somewhere you didn't choose. That breaks the "ever … anywhere" claim in Goal 12.
- **Fix:** Write straight to the chosen URL without `.atomic`, or state the gap. Make Goal 12 measurable: for example, nothing left in `tmp` or `Caches`.

### C-M12. The "refused moves" rule reads two ways and leaves cases undefined
- **Lenses:** design, style (Stage 6 also reported it)
- **Line:** 164.
- **Problem:**
  - The sentence reads as refusing moves *into* the root group or the bin. The intended rule is that the root group and the bin can't *be* moved.
  - It doesn't say what dropping onto the bin does.
  - It doesn't say what happens when you delete a group that contains the bin, or delete the bin itself.
  - "Inside the bin" and "the bin is off" (line 166) aren't defined.
- **Fix:**
  - Split the rule into refused targets and groups that can't be moved.
  - Define drop-on-bin as delete.
  - Define what deleting a group containing the bin, and deleting the bin, do.
  - Use `Meta/RecycleBinEnabled` for "the bin is off".
  - Add these cases to CUJ 8 and the tests.

### C-M13. The disk image isn't signed, so the `spctl` gate is likely to fail
- **Lenses:** design
- **Lines:** 55, 189–194.
- **Problem:**
  - The release steps don't run `codesign --timestamp` on the disk image itself.
  - `spctl -t install` is the check for installer packages, not disk images.
  - Hardened Runtime and secure timestamps aren't mentioned.
- **Fix:**
  - Sign the disk image.
  - Check it with `spctl -a -vvv -t open --context context:primary-signature`, and check the app with `-t exec`.
  - State that Hardened Runtime and `--timestamp` are on.

### C-M14. Non-goals and step text answer questions that are still listed as open
- **Lenses:** style, design
- **Lines:** 41, 64, 68, 69, 184.
- **Problem:**
  - Non-Goal 10 answers Question 1.
  - Goal 9 answers Question 2.
  - "There is no limit (Question 6)" answers Question 6.
- **Fix:** Mark those questions as answered, or reword the text as proposals.

### C-M15. The same thing has two different names
- **Lenses:** style, structural (Stages 5 and 6 also reported it)
- **Lines:** 131, 133, 155, 174.
- **Problem:**
  - `Pool.add`, `PoolCompactor` and `AttachmentPool` all name the same component.
  - The custom-field call has two different signatures.
- **Fix:** Use `AttachmentPool` everywhere, and the `FieldValue` signature everywhere.

### C-M16. Decisions 15 and 16 have no alternatives
- **Lenses:** structural
- **Fix:**
  - Add "Record only the deleted group", rejected because of how `Merger::mergeDeletions` works.
  - For Decision 16, add a custom-field alternative, or state that it's a mechanical choice.

## Nits (grouped)

- **Format consistency (structural, style):**
  - Goals mix bullets and paragraphs.
  - CUJ 9's outcome isn't bulleted.
  - CUJ 7 contains a comment about the document itself.
  - CUJs aren't in step order.
  - Step 2 bullets have no labels.
  - Alternative headings use two different suffixes.
  - The horizontal rules don't match `latchkee.md`.
- **Cross-links:** Non-Goals 6, 8 and 9 should point to Alternatives 19, 22 and 21. Link `latchkee.md` and PR #25 everywhere they appear. Pin the version of the KeePassXC source the merge claims were checked against.
- **Notes about the drafting process:** "During this drafting session" (line 199) and "The draft states this plainly" (line 98).
- **Throwing APIs:** `updateEntry` takes a closure that can't throw, so the new name checks can't throw from inside it. Also say whether name uniqueness is case-sensitive.
- **The diagram's "on success":** say "after the swap succeeds".
- **Coverage:** state the path filters, excluding `CArgon2` and tests, and the current baseline.
- **Vague wording:**
  - "about ten fixtures"
  - "costs nothing"
  - "worse than an in-memory string"
  - "the memory that can be locked"
  - "the commit count" (say `git rev-list --count HEAD`)
  - "finishes the app"
  - "blocks it elsewhere"
- **Missing detail:**
  - The rich test database's description leaves out the custom icon.
  - Nobody is named to make the KDBX 3.1 fixture.
  - The fuzz iteration count has no unit.
  - "Idle" isn't defined.
- **Unsupported claim:** "main reason to keep KeePassXC installed" (line 31).
- **Spelling:** British and American mixed ("honour", "behaviour").
