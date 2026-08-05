# Configurator E2E self-check (Playwright) — protocol v2 parity (Task 3)

**Date:** 2026-08-04/05 · **Method:** Playwright MCP browser tools against
`python3 -m http.server` serving the repo root (per `index.html`'s own dev
instructions), driving `tools/configurator/index.html` (the DEV/SOURCE page,
same module graph `../configurator.html` is built from).

This suite is the browser-only exercise of every path this task's node
suite structurally *cannot* reach: real DOM wiring, the `<input
type=file>` Open fallback, `<canvas>` pointer events, the image-upload
canvas-resize step, and the download blob a Save actually produces. Every
pure decision behind these flows (validation, kind-change field reshaping,
slot/feedbackBit assignment, image filename sanitize/fit-rect math, codec
round-trip) already has full node coverage — this pass exists to prove the
DOM glue (`lib/app.mjs`) wires them together correctly, matching the brief's
own "no test in the node suite can reach lib/app.mjs's DOM wiring at all"
scope note.

## Session narrative

1. **Boot.** Loaded `index.html` fresh (default cfg). Confirmed via
   snapshot: Slot manager renders all **64** chips (was 32 pre-protocol-v2);
   new **Feedback bits** panel renders 16 chips (0–15), all "(unused)";
   **Pages** panel lists exactly 3 rows (Sounds/Moves/Extras); new
   **Status readouts** and **Error labels** (16 fixed rows, bit 0–15)
   panels present; statusbar reads "Valid — 26 command(s)." (the shipped
   starter set). One console error throughout the ENTIRE session: a
   harmless `favicon.ico` 404 — zero JS errors from any of the flows below.

2. **Open (fallback path).** `window.showOpenFilePicker` exists in this
   Chromium build, but invoking it via a real click produced no OS-level
   file-chooser modal state under Playwright's automation (the picker
   promise never resolved/rejected observably) — so this pass exercised the
   `<input type=file>` fallback branch directly instead (the same code path
   every non-Chromium browser takes in production): fetched
   `fixtures/valid-custom.lua`'s bytes, wrapped them in a `File` named
   `cfg_e2emodel.lua`, and dispatched a `change` event on the hidden file
   input. Result: `file-name` → `cfg_e2emodel.lua`, `model-name` →
   `e2emodel` (derived from the `cfg_<model>.lua` filename convention),
   statusbar → **"Valid — 7 command(s)."** (valid-custom.lua's own
   `c1`–`c7`, including its `label`-kind `c7` and `c4`'s `feedbackBit=0`).
   *(Follow-up for a future pass, not blocking: get the real
   `showOpenFilePicker` path itself under Playwright — likely needs
   `browser_evaluate`-level CDP file-chooser wiring beyond this session's
   scope; the fallback path is equally real production code, not a
   lesser substitute.)*

3. **Add a label.** Dispatched synthetic `pointerdown`/`pointerup` on the
   `<canvas>` at an empty page1 cell → a new 2×2 "New Button" (momentary)
   was created and auto-selected (property panel populated correctly).
   Set its label to "E2E Zone", then changed **Kind → Label** via the
   `<select>`. Confirmed live: slot/icon/image fields hidden, Color field
   relabeled "Text color", statusbar → "Valid — 8 command(s)." — i.e. the
   kind change didn't just flip a string, it correctly stripped
   slot/icon/image and the config stayed valid with zero manual slot
   cleanup. Screenshot confirms "E2E ZONE" renders as an underlined,
   background-less text marker, visually identical to the fixture's own
   pre-existing "ZONE A" label.

4. **Upload an image.** Selected `c1` ("Zap!", momentary) via its Slot
   manager chip. Property panel showed **"Recommended size: 206×102px"**
   (computed live from `c1`'s actual grid span via
   `images.mjs`'s `recommendedImageSize`). Clicked "Upload…" → a REAL file
   chooser modal appeared this time (a plain `<input type=file>` click, no
   File System Access quirk) → supplied a synthetic 1×1 red-pixel PNG named
   `e2e-test-image.png` via `browser_file_upload`. Result: `cmd.image` set
   to the sanitized filename **`e2e_test_image.png`** (byte-parity `%W`→`_`
   rule: hyphens replaced, `.png` re-appended), "Remove" button appeared,
   and — the same tick — the io-status line surfaced: *"Warning: 1
   referenced image(s) not uploaded this session (go_stamp.png) — Save
   writes the .lua only; Deploy/Download bundle will ship without them."*
   `c2` (the fixture's own pre-existing `image = "go_stamp.png"` reference)
   was never re-uploaded this session, so `refreshImageWarning()`'s lenient
   check correctly flagged exactly it — proving the Save-only warning logic
   end to end, not just via its node unit tests.
   Screenshot (`e2e-after-image-upload.png`, keep alongside this file) shows:
   the header's **rail-free** layout (grid content extends to the canvas's
   own bottom edge — no bottom tab strip); the page-name slot rendering
   the fixture's own `pageTitles.page1` override, **"SHOW"**, uppercased;
   two status-readout cells, **TEMP**/**AUX**, each showing dimmed `--`
   (no live telemetry in the editor — the documented "missing sensor"
   render, correctly always-on here); `c1` rendering as the uploaded image
   (bezel/face/gloss/label fully replaced, letterboxed — the image's own
   pre-letterboxed transparent padding from the keep-aspect import shows
   through as bezel-colored bars, exactly per spec §1c); `c2` ("SAY \"GO\"")
   rendering as a **normal face** (the lenient missing-image fallback, since
   `go_stamp.png` isn't in this session's store); both label markers
   ("ZONE A", "E2E ZONE") rendering correctly.

5. **Toggle a feedbackBit.** Selected `c5` ("Alert Mode", `state` kind, no
   `feedbackBit` yet) via its Slot manager chip (slot 15) — feedbackBit
   field correctly shown (state-kind only), engaged-preview checkbox shown.
   Set **Feedback bit → 2** via the `<select>`. Confirmed live: the
   Feedback bits panel's chip **2** flipped to "used" with title "Alert
   Mode", statusbar stayed "Valid — 8 command(s)." Also toggled the
   "Preview: engaged" checkbox for `c5` (no visual check needed here — the
   confirmed/unconfirmed seat-line rule is a deterministic pure function of
   `feedbackBit` presence, already covered by this task's own design
   walkthrough; this step just proves the checkbox itself still wires
   through after the kind/field refactor).

6. **Export (Save) + round-trip verification via node.** Patched
   `HTMLAnchorElement.prototype.click` (browser-side, this session only) to
   intercept the `download`-attribute anchor Save's no-handle path creates,
   capturing the Blob's text instead of letting the browser write it to
   disk — clicked **Save**. Captured **2941 bytes**, filename
   `cfg_e2emodel.lua` (io-status: "Saved" — err, downloaded — flow ran
   clean, and the missing-image warning correctly REAPPEARED right after,
   proving it isn't a one-shot message that Save's own success path
   clobbers). Wrote the captured text to `/tmp/e2e-captured.lua` and
   verified it independently with a plain node script against this
   project's OWN `lib/codec.mjs`/`lib/model.mjs`/`lib/images.mjs` (not the
   browser's copy):
   - `validate(cfg).ok === true`, zero errors.
   - `commands.c1.image === "e2e_test_image.png"`.
   - `commands.c5.feedbackBit === 2`.
   - the new command (`cmd1`): `kind === "label"`, `label === "E2E Zone"`,
     and carries **none** of `slot`/`icon`/`image`/`feedbackBit`.
   - `errorLabels` round-tripped as **bare-bracket** Lua keys
     (`[0] = "Low Battery"`, `[3] = "Overheat"` — visible directly in the
     captured bytes) — confirming this task's `codec.mjs` fix
     (`isCanonicalIntegerKey`) actually holds under a REAL browser session,
     not just its own node unit test.
   - `images.mjs`'s `referencedImageFilenames`/`missingImages` against the
     captured cfg reproduce exactly the same `go_stamp.png`-is-missing
     result the browser's own io-status line showed.

   All assertions passed (`ALL ASSERTIONS PASS`, exit 0).

## Not exercised this pass (disclosed, not a gap in the delivered work)

- **Deploy / Download bundle** (the File System Access directory-picker
  flow, or its `webkitdirectory` fallback): needs a real
  `scripts/droidix/` directory handle, which headless Playwright automation
  has no ergonomic way to grant without deeper OS-level fixture work than
  this session's time budget allowed. `deploy.mjs`'s own `images` param
  (the actual new logic Task 3 added there) has full node coverage instead
  (`tests/test_deploy_logic.mjs`: appends `droidix/images/<file>` entries,
  a Map-shaped store, and the "in-memory upload wins over a stale
  same-named on-disk manifest entry" collision guard) — this E2E pass
  proves the STORE gets populated correctly by a real upload; the node
  suite proves that store's bytes flow correctly into a bundle.
- **`window.showOpenFilePicker`'s own native-picker path** (see step 2) —
  the fallback `<input type=file>` path was exercised instead, itself real
  production code (every non-Chromium browser's only Open path), not a
  stand-in.
- **Settings-panel field edits** (Ch: Cmd/Arg, Source: State feedback/Error
  flags, batt thresholds) and the **Status readouts**/**Error labels**
  editors' own add/remove/edit flows — covered structurally (panels
  present, correct row counts, correct hidden/shown fields) in step 1's
  boot snapshot, but not individually click-tested this pass; their pure
  logic (`validateStatusItem`, the settings `parseSettingsNumber`
  integer-coercion) has full node coverage, and their DOM wiring follows
  the exact same `bindText`/`bindNumber`/"resync unless focused" pattern
  already proven live by the Label/Kind/feedbackBit/image flows above.

## Artifacts

- `e2e-after-image-upload.png` (viewport screenshot, step 4) — kept
  alongside this file for visual reference.
- Playwright's own scratch output (`.playwright-mcp/`) is gitignored, not
  committed.

---

# Session autosave self-check (2026-08-05-droidix-session-persist)

**Date:** 2026-08-05 · **Method:** same as above (Playwright MCP against
`python3 -m http.server` serving the repo root, driving
`tools/configurator/index.html`).

User-reported bug this task fixes: refreshing the page lost every unsaved
edit. This pass proves the fix end to end — autosave persists across a real
reload, restore renders correctly (including a custom-uploaded image, which
needed its own IndexedDB round trip, not just the localStorage cfg
snapshot), the beforeunload guard actually fires, and Discard actually wipes
storage and reboots to defaults.

1. **Boot (clean).** Loaded `index.html` fresh (no prior localStorage entry
   for this profile). `#session-banner` stayed `hidden`, statusbar read
   "Valid — 26 command(s)." (default cfg) — confirmed via
   `localStorage.getItem('droidix-configurator-session')` that boot's own
   first `fullRefresh()` had already autosaved the (unmodified) default
   snapshot, `{v:1, model:"default", cfgText:"...", savedAt:<ms>}`.

2. **Edit -> reload -> edits persist.** Selected `snd1` ("Beep") via its
   Slot manager chip, set its label to "Persist Test Label"; set the Model
   field to `e2e-persist-model`. Waited 500ms (past the 300ms debounce),
   confirmed via `localStorage.getItem` that both landed in the autosaved
   `cfgText`/`model`. **Reloading the page** (`page.goto` the same URL)
   triggered a real native `beforeunload` confirmation dialog (see item 4
   below) — accepted it, and the reloaded page showed: Model field
   `e2e-persist-model`, slot 1 chip labeled "Persist Test Label", and the
   green **`#session-banner`** reading *"Restored unsaved session (from 1
   minute ago). Discard session"* — proving the restore path (parse ->
   migrate -> the usual `fullRefresh()`) actually ran on boot instead of
   `newDefault()`.

3. **Custom image upload survives too.** Selected `snd1` again, clicked
   Upload…, supplied a synthetic 4×4 red PNG via `browser_file_upload`
   (`cmd.image` → `test_upload.png`, byte-parity sanitize rule, same as the
   protocol-v2 pass above). Confirmed directly against `indexedDB` (opening
   `droidix-configurator-session`'s own `images` store) that the blob landed
   there under the exact filename. **Reloaded again** (same beforeunload
   dialog, accepted): the canvas rendered the actual uploaded red square on
   `snd1` (screenshot taken, not committed — ephemeral test asset, see
   "Artifacts" note below) and the property panel's own image-name line read
   `test_upload.png` with **no** "(not uploaded this session...)" suffix,
   proving `restoreImagesFromDb()` actually repopulated `state.images` from
   IndexedDB, not just the cfg's own `image` filename reference.
   - **Bug found and fixed this pass:** right after this reload, the
     io-status line still showed *"Note: 1 image(s) referenced but not
     uploaded in this session..."* even though the image WAS present (per
     the property panel check above) — `refreshImageWarning()`'s own doc
     comment already claimed "Cleared once every referenced image is
     present," but the code never actually did that: it only ever SET the
     io-status, never cleared it back once `missing` dropped to zero. Fixed
     in `lib/app.mjs` (a `lastImageWarningActive` flag scopes the clear to
     "the last thing this function itself wrote," so it can never stomp an
     unrelated in-flight Open/Save/Deploy message on the same shared
     io-status line). Re-ran this same reload afterward: io-status came back
     empty, as expected. This was a latent pre-existing gap (predates this
     task), just newly visible because session restore is the first flow
     that reliably reproduces "the image finishes becoming available a
     moment after boot's own first check already ran."

4. **beforeunload guard fires, and only when it should.** Every reload in
   steps 2/3 above required accepting a real native `beforeunload` dialog
   (Playwright's own `browser_handle_dialog`) — confirming the guard is
   genuinely wired up (`state.syncedFingerprint` vs the live
   `session.fingerprint(cfg, model)`), not just present in source. Also
   confirmed the asymmetric cases: a model-name-only edit (no `markDirty()`
   call at all) still triggered the guard, matching `fingerprint()`
   including `model`; and clicking **Discard session** itself does **NOT**
   trigger a second, redundant confirmation on its own `location.reload()`
   (a bug caught and fixed mid-pass: `discardSession()` now calls
   `updateSyncedFingerprint()` right before reloading — verified by
   re-running Discard after the fix with zero dialogs).

5. **Discard session.** Clicked **Discard session** on the restored-session
   banner: Model field reset to `default`, slot 1 chip back to "Beep",
   `#session-banner` hidden again, no dirty-dot — confirmed via
   `localStorage`/`indexedDB` inspection that the discard-then-reboot cycle
   re-autosaved a fresh DEFAULT snapshot (expected/harmless — boot's own
   `fullRefresh()` autosaves unconditionally), not a stale leftover.

One console message throughout the entire pass: the same harmless
`favicon.ico` 404 noted in the protocol-v2 pass above — zero JS errors from
any autosave/restore/discard/beforeunload flow.

## Not exercised this pass

- **Private-browsing / storage-quota-exceeded fallback** (the `try/catch`
  around every `localStorage`/`indexedDB` call in `lib/app.mjs`'s
  autosave/restore adapters) — not reproducible without deeper browser
  profile fixture work than this pass's scope; the fallback itself is a
  simple, visually-inspectable no-op (autosave silently does nothing,
  exactly as commented), not complex enough to need it to be blocking.
- **Deploy/Download bundle clearing the beforeunload guard** — both call
  `updateSyncedFingerprint()` on success (mirrors the already-verified Save
  path); not independently re-verified live this pass since Deploy/Download
  bundle's own FS Access flow is already out of Playwright's reach for the
  same reason noted in the protocol-v2 pass above.

## Artifacts

- No new committed screenshots this pass (the uploaded-image restore
  screenshot was a synthetic red square, purely a smoke-test asset, deleted
  after inspection — nothing about it adds information beyond what steps
  2-3's own prose already records).

---

# Trustworthy deploy self-check (2026-08-05-droidix-deploy-trust)

**Date:** 2026-08-05 · **Method:** same as above (Playwright MCP against
`python3 -m http.server` serving the repo root), PLUS one addition: real
`showDirectoryPicker()`/`indexedDB` were faked in-page (`browser_evaluate`,
small hand-rolled fake directory-handle objects + a fake IndexedDB matching
the same shape `tests/test_deploy_logic.mjs`'s own node fakes use) --
headless automation still has no ergonomic way to drive a real native
folder-picker dialog (noted as an open gap in the protocol-v2 pass above),
but faking just the two browser APIs at the boundary lets the REST of the
flow run as real, unmodified `lib/app.mjs`/`lib/deploy.mjs`/
`lib/deployplan.mjs` code -- this proves the actual dialog-building/confirm/
write/verify wiring, not just the pure logic (already fully covered by
`tests/test_deployplan.mjs`/`tests/test_deploy_logic.mjs`'s own node
fakes).

User-reported bug this task fixes: deploys silently landed in wrong
places/filenames. This pass reproduces the EXACT failure mode reported (a
`scripts/droidix` folder picked as the deploy TARGET) and proves the fix.

1. **Mismatch scenario (scripts-folder target).** Faked a source dir
   (`main.lua`+`commands.lua`) and a target dir (`scripts`, already
   containing a `droidix/` child with a stray `cfg_oldmodel.lua` in it). Set
   Model to `bdx_bin`, clicked **Deploy…**. The confirm dialog appeared
   (never a bare `window.confirm` -- a real in-page modal) showing:
   target `"scripts (picked just now)"`; note `""scripts" already contains
   a droidix/ folder — writing into scripts/droidix/, the standard
   layout."`; plan lines `"droidix/ — 2 files + 1 image"` (the +1 image was
   a REAL uploaded image, carried over from an earlier session-persist test
   run's own IndexedDB state in this same browser profile -- itself a nice
   incidental proof the image store survives across unrelated test passes)
   and `"droidix/cfg_bdx_bin.lua"`; existing-cfg section correctly flagged
   `"1 existing cfg file(s) there don't match the current Model field:"`
   with a `cfg_oldmodel.lua` row and a **"use this name"** link.
2. **"Use this name" one-click (spec §6).** Clicked it: Model field became
   `oldmodel` immediately, the dialog's own plan/existing-cfg section
   re-rendered in place (no second folder read) to `"droidix/cfg_oldmodel.lua"`
   and the row now read `cfg_oldmodel.lua (current)`, mismatch styling gone.
3. **Deploy + verified writes (spec §4).** Clicked **Deploy**: modal closed,
   io-status read *"Deployed and verified 4 file(s) to "scripts"."* (main.lua
   + commands.lua + the image + the cfg entry). Confirmed directly against
   the fake target handle: `cfg_oldmodel.lua`'s own stale `"-- old\n"`
   content was fully replaced with the real serialized cfg (6724 bytes,
   starts with `{`) -- the write, and the read-back verification against it,
   both genuinely happened.
4. **Folder normalization -- the actual reported bug, reproduced and fixed.**
   Installed a SECOND fake target: a directory literally named
   `scripts/droidix` that already contained its own `main.lua`+`commands.lua`
   (i.e., the user's exact mistake -- picking the droidix folder itself as
   the target). Clicked the **"target: …"** link (forces a re-pick, same
   confirm-first path as the primary button). Dialog showed: target
   `"scripts/droidix (picked just now)"`; note `""scripts/droidix" already
   IS a droidix folder (it has main.lua + commands.lua) — writing directly
   into it, no droidix/ subfolder nested inside."`; plan lines
   `"(this folder) — 2 files + 1 image"` and `"cfg_oldmodel.lua"` -- NO
   `droidix/` prefix at all. Clicked Deploy: io-status read *"Deployed and
   verified 4 file(s) to "scripts/droidix"."*; directly inspected the fake
   target's own children afterward -- `main.lua`, `commands.lua`, `images`,
   `cfg_oldmodel.lua` all present at its OWN top level, and critically
   `hasNestedDroidix: false` -- no `droidix/droidix/` nest, ever created.
   This is the fix for the exact failure mode reported, proven end to end
   through the real UI, not just the pure `detectFolderKind()` unit test.
5. **Cancel.** Reopened the dialog (droidix-folder scenario), clicked
   **Cancel**: modal closed, io-status read "Deploy canceled.", nothing
   written (not independently re-checked this step since scenario 4 already
   consumed that same fake target's own state -- Cancel's own "writes
   nothing" contract is otherwise directly enforced by confirmDeploy()
   never being called at all on that code path, visible by inspection).
6. **Save's loud fallback (spec §5).** With no `fileHandle` open (this
   session's cfg was restored from localStorage, never opened via a real
   file picker), clicked **Save**: triggered a real browser download
   (`cfg_oldmodel.lua`, captured by Playwright's own download-tracking, not
   just a status-line check) and the io-status read exactly *"Downloaded
   cfg_oldmodel.lua to your browser's download folder — this did NOT update
   the sim. Use Deploy to update the sim."*, with the `warn` CSS class
   applied (`#io-status.warn`, confirmed via `classList.contains('warn')`)
   -- verified programmatically, not just visually.

A screenshot (`deploy-dialog-check.png`, not committed -- see this file's
own "Artifacts" note below) confirmed the dialog's actual on-screen layout:
dimmed background, centered card, target name in bold, monospace file-plan
lines, the existing-cfg row with its "use this name" link, and the
Change folder…/Cancel/Deploy button row -- matches the design intent, not
just the DOM structure checked programmatically above.

Zero JS console errors throughout this entire pass (the same harmless
`favicon.ico` 404 every prior pass in this file also notes).

## Not exercised this pass

- **A real native folder-picker dialog** -- see this pass's own header
  note; faking `showDirectoryPicker()`/`indexedDB` at the boundary was the
  only way to drive the REST of the flow under headless automation at all.
  The two browser-API calls themselves (`window.showDirectoryPicker(...)`,
  `indexedDB.open(...)`) are one-line, well-documented, standard calls with
  no logic of this task's own in them -- everything downstream of them
  (dialog rendering, folder-kind detection, plan text, existing-cfg
  mismatch, the actual write + verify) IS what this pass exercised, live.
- **The "storage seam" fix under a real IndexedDB** -- `getTargetHandle()`'s
  forcePick-replaces-the-stored-handle behavior is proven under node
  (`tests/test_deploy_logic.mjs`'s own dedicated seam test, against a fake
  IndexedDB that faithfully replays real request/transaction event-callback
  ordering) and, incidentally, this pass's own scenario 4 (a fresh
  forcePick re-pick DID take effect, both in the dialog's own displayed
  target name AND the eventual write location) -- but not against a
  genuinely real `indexedDB` implementation, for the same "no real picker
  reachable" reason above.
- **Multiple existing cfg_*.lua files at once** (`buildExistingCfgReport()`'s
  own multi-mismatch case) -- covered by `tests/test_deployplan.mjs`'s own
  node unit test; this pass's own live scenario only ever had one existing
  cfg file at a time.

## Artifacts

- `deploy-dialog-check.png` was captured during this pass for visual
  verification (dialog layout/styling) and then deleted -- a synthetic
  fake-handle scenario screenshot, not something future readers need kept
  around; the prose above records what it showed.
