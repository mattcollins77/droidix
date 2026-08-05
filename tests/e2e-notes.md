# Configurator E2E notes

Playwright-driven smoke/fidelity pass for `tools/configurator.html`
(`docs/superpowers/plans/2026-08-04-droidix-configurator.md`). Pure logic
(codec, validation, geometry, drag/resize math, add/delete/slot assignment,
page/selection reducers, manifest/zip building) is covered by `node
tools/configurator/tests/run.mjs` — this file is for the DOM/canvas/file-I/O
glue that can't be node-tested (event wiring, CSS, actual pixel output, real
downloads), driven with Playwright's browser tools during review. Re-run this
whole script (or at least the "Task 4 checklist" section below) after any
change to `tools/configurator/**` before calling a review pass done.

## Setup

`file://` is blocked for the built page in some browser/tooling contexts
(and Playwright's own security policy blocks `file:` navigation outright),
so serve the repo over a plain static server first:

```
python3 -m http.server 8791 --bind 127.0.0.1   # from the repo root
```

Then navigate to `http://127.0.0.1:8791/tools/configurator.html` — this is
the single-file BUILT artifact (`node tools/configurator/build.mjs`
regenerates it from `tools/configurator/index.html` + `lib/*.mjs` +
`data/*.mjs`; run that first if you've edited the source and want to test
the latest build — `test_build_drift.mjs` fails the node suite if you forget).
`tools/configurator/index.html` itself only works over a real server too
(real ES modules, blocked on `file://`) — same URL swap
(`.../tools/configurator/index.html`) exercises the pre-build source
directly, useful when iterating.

**Native pickers can't be driven headlessly** (`showOpenFilePicker`,
`showDirectoryPicker` — no automated driver can click through a real OS file
dialog): every step below that needs one instead **stubs the picker function
out first** (`delete window.showOpenFilePicker` before clicking Open forces
the `<input type=file>` fallback; a fake `window.showDirectoryPicker`
returning small in-memory fake directory-handle objects — same
`entries()`/`getDirectoryHandle()`/`getFileHandle()`/`queryPermission()`/
`requestPermission()` shape `test_deploy_logic.mjs`'s own fakes use — drives
Deploy/Download-bundle's source-read and write-out logic for real). A
downloaded file can be captured without a real browser download dialog by
monkeypatching `HTMLAnchorElement.prototype.click` before triggering
Save/Download bundle (both go through `fileio.mjs`'s `downloadBytes`, a
`Blob` + `<a download>` click) — grab `this.download`/`this.href`, then
`fetch(href)` the blob back as text/bytes.

## Happy-path script

1. **Load.** Page title "Droidix Configurator"; no console errors besides
   a harmless missing-favicon 404. Canvas renders the default config's
   Sounds page: hero/standard orange sound buttons (Beep with a speaker-
   placeholder icon), green Laugh/Grumble, red Alarm, blue Sad/Excited,
   steel Chat 1/2, red Random bar, every button label **UPPERCASE** (matches
   `main.lua`'s own `cmd.eyebrow = cmd.label:upper()` transform ahead of
   `CP.drawButton` — see the Task 4 checklist below, item 1, for the fidelity
   gap this used to have); header shows demo battery/signal/SAFE chip/gear;
   rail shows SOUNDS/MOVES/MOODS/SLIDERS with SOUNDS active (orange
   indicator + white text). Status bar: "Valid — 26 command(s)." in green.
   Compare against `tools/mockups/redesign-tool.png` — same composition
   (hull/bezel/face/gloss/rail/header), font differences OK.

2. **Select a button.** Click "Whistle" on canvas. Property panel
   populates (Label "Whistle", Kind "Momentary", Color "orange", Icon
   "(none)", Slot "2", Page "Sounds"); canvas draws a caution outline + 8
   resize handles around it. Slot manager's chip "2" highlights orange
   (same face color); no chip should look "used" without a matching
   command.

3. **Kind change.** With Whistle selected, set Kind to "Latched" — the
   Slot field hides, Mode (default "A") + Mode value (default 0) fields
   and the "Preview: engaged" checkbox appear. Toggling "Preview: engaged"
   draws a white seat-line + brighter face on the canvas button
   immediately (ephemeral — never part of the saved config). Switch Kind
   back to "Momentary" — Slot reappears, pre-filled with a freshly
   assigned free slot.

4. **Color / icon.** Change Color and Icon selects — canvas button
   updates its face tint and shows a tinted-circle-with-initial-letter
   placeholder for the chosen icon (real PNGs are out of scope — see
   "Known, in-scope limitations" below; the placeholder draw is a
   swappable function, `render.setIconDrawer`).

5. **Move between pages.** Set Page to "Moves" — the button relocates to
   the Moves tab; if its old `at` collides with an existing Moves button,
   it's auto-repositioned to the first free 2-wide cell rather than
   silently producing an overlap. Status bar stays "Valid".

6. **Drag to move.** Select a button with free space nearby (e.g. drag
   "Chat 1" into the empty gap between "Chat 2" and "Random" on row 6 of
   Sounds) — canvas snaps to whole cells as you drag; releasing over a
   valid cell commits the move (status bar recomputes, still valid). Cell
   pixel centers for a drag's start/end points are easy to compute exactly
   (rather than eyeballing screenshot coordinates) via
   `NS.render.layout()` + `NS.geometry.cellRect(area, at, w, h, gap)` in a
   `browser_evaluate` call, then driving `page.mouse.move/down/move.../up`
   at those coordinates (`browser_run_code_unsafe`) — `NS` is the built
   page's own module-namespace object and is reachable from an external
   `evaluate()` call since it's a top-level `const` in the same window
   realm.

7. **Invalid drop reverts.** Drag a button on top of a neighbor (e.g.
   "Whistle" onto "Chirp") — releasing leaves both buttons exactly where
   they started (no partial/corrupted state); the config is still valid
   afterward.

8. **Resize via handle.** Select a button, drag one of its 8 handles (e.g.
   the west-edge handle of "Scream") — the button's width/anchor updates
   live, snapped to cells; an invalid resize (would overlap/overflow)
   reverts on release the same way an invalid move does.

9. **Add.** Click an empty cell (e.g. on the Sliders page, below the two
   existing sliders) — a new 2x2 "New Button" (momentary, first free slot,
   current page) appears selected. If a page's grid has no room, or every
   slot 1-32 is taken, the status bar reports "Can't add a button here"
   instead of silently failing.

10. **Delete.** With a button selected, press Delete/Backspace (not while
    focused in a text field) or click "Delete button" in the panel — the
    button disappears, selection clears, command count drops by one.

11. **Slot manager.** 32 chips, 1-32; occupied chips tint to the owning
    command's face color; a slot claimed by two commands (create this by
    hand-editing a Slot field to collide) outlines red as a duplicate and
    the status bar shows the real `model.mjs` "duplicate slot N: id"
    error. Clicking the status bar re-selects the offending command
    (switching page if needed) — verified against `commands[i].slot` path
    errors and message-embedded-id errors alike. Clicking any OCCUPIED
    chip (not just a duplicate one) also re-selects its owning command
    (switching page if needed) — the slot manager is a navigation aid, not
    just a display.

12. **Pages panel.** Shows all 4 canvas pages with live counts; a page
    with 0 commands (delete both Sliders entries to test) shows "empty —
    won't appear" instead of a count, matching the real
    `Pages.pagesFor`/`main.lua` behavior that such a page never appears on
    the radio.

13. **Settings.** Expand the collapsed "Settings" `<details>` — every
    field (channels, sources, battery thresholds, page-switch source,
    debug overlay) is pre-filled from the in-memory config; editing any of
    them sets the dirty dot without affecting the canvas or command
    validity (these fields aren't part of `model.mjs`'s `validate()`
    scope). After a real Open (see item 14), every field re-points at the
    newly opened cfg (`refreshSettingsForm()`) rather than continuing to
    show/silently-edit the previous file's now-orphaned values (a real bug
    found and fixed during Task 3's own Playwright pass — see
    `app.mjs`'s `wireSettingsForm()` comment).

14. **Top bar: Open / Save / Deploy / Download bundle (real, Task 3).**
    - **Open.** `hasOpenPicker()` true (Chrome/Edge) → native
      `showOpenFilePicker`; stub it away
      (`delete window.showOpenFilePicker`) to force the fallback
      `<input type=file>` (click Open…, then `browser_file_upload` — the
      file chooser event is intercepted, no real OS dialog). Drag-dropping
      a `.lua` file anywhere onto the page works too (same `loadFromFile()`
      entry point). A file named `cfg_<model>.lua` prefills the Model field
      with `<model>` (`fileio.deriveModelFromFilename`); any other name
      leaves the Model field as whatever it was. **Blur-on-open**: if a
      Pages-panel title `<input>` is focused when a new file loads, it's
      blurred and resynced to the NEW file's own title override
      BEFORE the new cfg is swapped in (`fileio.activeIsPageTitleInput` +
      `app.mjs`'s `blurStalePageTitleInput()`) — stale typed text from the
      file being replaced must never leak into the newly opened file's
      `pageTitles`.
    - **Save.** Writes through `state.fileHandle` if Open used the real
      picker (re-requests readwrite permission first); otherwise (fallback
      input/drag-drop, or a lost/denied permission) downloads
      `cfg_<model>.lua` (`fileio.cfgFilename` -> `sanitizeModelName`, TRUE
      byte-for-byte parity with `main.lua`'s own `<modelkey>` derivation —
      config.lua's `C.modelKey` gsubs BYTES, not characters, so a multi-byte
      UTF-8 model name gets one `_` per byte, not per character, and an
      empty name sanitizes to `""` (`cfg_.lua`), never a friendlier
      default — see README's "Per-model buttons" and `sanitizeModelName`'s
      own header comment in `lib/fileio.mjs` for the exact rule and
      `tools/configurator/tests/test_fileio.mjs` for the byte-level cases).
      **Save always follows the OPENED file/handle, never the
      editable Model-name field** — typing a different model name changes
      where the NEXT Save/Deploy/Download WOULD write (and a fallback
      Save's filename), but does not redirect an in-place Save away from
      the file that's actually open; rename intentionally by using Save As
      workflow (open a differently-named file, or clear the handle by
      opening via drag-drop/fallback input) if you want a real rename. io-
      status confirms which path fired ("Saved to …" vs "Downloaded …").
    - **Deploy.** Gated on `deploy.isFSAccessSupported()` (Chromium only —
      no writable-directory fallback exists at all; the button is disabled
      + retitled and `#browser-note` explains why on an unsupported
      browser). One remembered target (IndexedDB role `"target"`); the
      small "target: …" link force-re-prompts to switch targets. Progress
      reports `Deploying… N/total (path)` per file; on success,
      `Deployed N file(s) to "target".`; on a mid-deploy failure, the
      message keeps the last completed progress count —
      `Deploy failed after N/total: <error>` — rather than just
      `Deploy failed: <error>` (Task 3 review finding, fixed in Task 4;
      `deployEntries`'s own per-entry `onProgress` firing order is unit-
      tested in `test_deploy_logic.mjs`). Reproducing this live needs a
      fully-faked `window.showDirectoryPicker` (source + target) **and** a
      fully-faked `indexedDB` (a real IndexedDB `put()` throws
      `DataCloneError` on a plain fake handle object with methods —
      structured-clone can't serialize it) — a real browser's own global
      `indexedDB`/`showDirectoryPicker` accessors turned out to not be
      reassignable from an external `evaluate()` in this pass, so this
      specific failure-message format was verified by code review +
      `test_deploy_logic.mjs`'s progress-order coverage instead of a live
      repro; a real Deploy (source/target grant + write) is otherwise
      exercised only by `test_deploy_logic.mjs`'s fakes, same scope note
      as Task 3's own pass.
    - **Download bundle.** Same manifest+cfg-entries as Deploy, zipped
      (`zip.mjs`, STORE-only) and downloaded as `droidix-bundle.zip`;
      falls back to a `webkitdirectory` folder picker for the source read
      on a non-Chromium browser (works even with zero File System Access
      support).
    - **Export gate.** On load (valid cfg), Open/Save/Deploy/Download are
      all enabled. Break validity (e.g. select a command and set its Slot
      field to a duplicate) — Save/Deploy/Download visibly dim
      (`opacity: 0.4`, `cursor: not-allowed`, native `disabled` — clicking
      them does nothing) while Open stays fully enabled. Fix it back — all
      three re-enable immediately, no reload needed.

15. **Editable tab names.** In the Pages panel, each row's title looks
    like plain text but is an `<input>` — type into "Sounds" (e.g. "Show
    Time") and the canvas rail's SOUNDS tab immediately relabels to "SHOW
    TIME" (uppercase display of the as-typed text — verify the
    Pages-panel field itself still shows "Show Time", NOT force-
    uppercased, only the canvas rail uppercases). Typing must never steal
    focus/reset the cursor mid-keystroke (`fullRefresh()` runs on every
    keystroke; the pages-list DOM is built once at boot and only has its
    `.value` resynced when NOT focused). Clear the field back to empty —
    the placeholder ("Sounds") reappears and the rail reverts to "SOUNDS".
    This is lenient: an override is never a validation error, so the
    status bar/Save-gate above is unaffected by anything typed here.

## Custom-fixture edit + export round-trip

The repeatable version of "load a real file, edit it several ways, export,
and prove the output is exactly right" (rather than eyeballing it):

1. Copy `tools/configurator/fixtures/valid-custom.lua` to a
   `cfg_<model>.lua`-shaped name (so Open's filename-derived model-name
   prefill has something to key off) somewhere `browser_file_upload` can
   reach it, e.g. `cfg_e2emodel.lua`.
2. Stub `window.showOpenFilePicker` away, click Open…, `browser_file_upload`
   the copied fixture. Confirm: Model field "e2emodel", file-name
   "cfg_e2emodel.lua", status "Valid — 6 command(s).".
3. Make the four edits (any concrete choice works, e.g.):
   - **Move a button to a free area** — real canvas drag (see item 6
     above for the `NS.render.layout()`/`NS.geometry.cellRect()` coordinate
     trick), e.g. `c2` ("Say \"Go\"", `sounds`, originally `at=4`) → a
     free cell like `at=21`.
   - **Change a color** — select a command, change its Color `<select>`,
     e.g. `c1` ("Zap!") green → steel.
   - **Add a latched button** — click an empty cell on any page to add a
     momentary "New Button", then set its Kind to "Latched" and give it a
     distinct label.
   - **Rename a tab title** — type into any Pages-panel title input, e.g.
     "Moves" → "MOVEMENT".
4. Monkeypatch `HTMLAnchorElement.prototype.click` (see Setup above) to
   capture the next `download`-attribute anchor click, then click Save
   (writes through no handle here — the fallback-input Open from step 2
   never got one — so this always downloads). *(Playwright MCP's own
   `browser_click` tool actually intercepts and auto-saves real
   `<a download>` clicks on its own — check the tool's own response for a
   "Downloaded file … to …" line — so the manual monkeypatch is a fallback
   for MCP setups that don't do this.)*
5. **Node-diff against an independently-recomputed expectation** — a
   node script that: `codec.parse()`s the ORIGINAL (unedited)
   `valid-custom.lua`, applies the identical 4 edits programmatically
   (mutate the parsed JS object directly — move `c2.at`, set `c1.color`,
   `push()` the new latched command object, set
   `cfg.pageTitles.moves`), `codec.serialize()`s the result, and asserts
   that string is BYTE-IDENTICAL to the browser-downloaded file's own
   text. Also re-`parse()`s the downloaded file and asserts
   `model.validate(...).ok` and that re-`serialize()`-ing it reproduces
   the same bytes (codec round-trip stability). All three checks passed
   byte-for-byte in the Task 4 pass (2403-byte file, see the checklist
   below) — this is the strongest export-correctness proof available
   short of comparing against a hand-maintained golden fixture, and
   doesn't need one (it re-derives "expected" from the same codec the app
   itself uses, applied to the same untouched original fixture already
   committed at `tools/configurator/fixtures/valid-custom.lua`).

## Known, in-scope limitations (not defects)

- Icon placeholders reduce to a single initial letter, so several of the
  repo's `face-*` icons (all named `face-<something>`) render the same
  "F" glyph until real PNG loading is wired (expected per the brief's
  "tinted circle w/ initial" placeholder spec — the placeholder draw is a
  swappable function, `render.setIconDrawer`, so this is a deliberate,
  isolated deferral, not a design dead-end).
- A newly added button always defaults to `kind: "momentary"` regardless
  of which page it lands on (so a button added on the Sliders page draws
  as a slider track with an arbitrary momentary command underneath, since
  rendering follows the PAGE's kind, matching `main.lua`'s own
  `page.kind`-driven dispatch) — change its Kind afterward if that's not
  what's wanted.

## Task 4 checklist (fidelity + E2E pass, 2026-08-04)

Full pass against `tools/configurator.html` served at
`http://127.0.0.1:8791/tools/configurator.html`, real Chromium via
Playwright, following the scripts above. Outcomes:

1. **New default → screenshot vs `tools/mockups/redesign-tool.png`.**
   PASS after one fix. Composition (hull/bezel/face/gloss/rail/header) and
   colors matched immediately. Found one real fidelity gap the screenshot
   comparison surfaced: `render.mjs`'s `drawButton()` was drawing grid
   button labels AS TYPED ("Whistle") instead of uppercased ("WHISTLE"),
   unlike the real Lua renderer (`main.lua`: `cmd.eyebrow =
   cmd.label:upper()` fed to `CP.drawButton`, whose own comment says
   "UPPERCASE is the CALLER's responsibility") and unlike this same file's
   own `drawSlider()` (already uppercased its eyebrow text) — a genuine
   inconsistency, not a design choice. Fixed (one-line, `label =
   (cmd.label || "").toUpperCase()`); re-screenshotted, now matches. Only
   remaining, EXPECTED difference: the mockup's speaker glyph on "Beep" vs
   the configurator's tinted-circle-with-initial placeholder (documented
   limitation above, real icon loading out of scope).
2. **Load `valid-custom.lua` → edit (move/color/add latched/rename tab) →
   export → node-diff.** PASS. See "Custom-fixture edit + export
   round-trip" above for the exact steps; all three checks (byte-identical
   vs. independently-recomputed expectation, `validate().ok === true`,
   round-trip-stable) passed on the first try after the render fix above
   (2403-byte downloaded file).
3. **Invalid-drop revert.** PASS. Dragging "Whistle" (at=4) onto "Chirp"'s
   position (at=6) left both buttons in their original positions on
   release; status bar stayed "Valid — 26 command(s)." throughout.
4. **Slot-manager click-through.** PASS. Clicking slot chip "1" (Beep's
   slot) re-selected Beep in the property panel (label/slot/page all
   updated) without changing pages.
5. **Export-gate disable on induced invalid state.** PASS. Setting Beep's
   Slot field to "2" (Whistle's slot, a duplicate) produced status
   "Invalid: duplicate slot 2: snd2" and disabled Save/Deploy/Download
   (visibly dimmed) while Open stayed enabled; reverting the slot to "1"
   re-enabled all three immediately, no reload.
6. **Blur-on-open behavior.** PASS. Focused the Sounds page-title input,
   typed stale text WITHOUT blurring, then Opened `valid-custom.lua`
   (fallback `<input type=file>` path) — the title input ended up showing
   the newly opened file's own override ("SHOW", from its
   `pageTitles.sounds`) and lost focus, i.e. the stale text was discarded
   rather than leaking into the new file's `pageTitles`.
7. **Deploy-failure progress-count message** (Task 3 review finding, code
   fix landed this task). Verified by code review + `test_deploy_logic.mjs`
   coverage, not a live repro — see item 14's Deploy bullet above for why
   (real `indexedDB`/`showDirectoryPicker` globals weren't reassignable
   from an external `evaluate()` call in this environment).

Console messages across the entire session: 0 errors/0 warnings besides the
one harmless missing-favicon 404 on initial load.

Suites at the end of this pass: JS `node tools/configurator/tests/run.mjs`
— 8 files, all green; Lua `for f in tests/test_*.lua; do lua5.4 "$f"; done`
— 12 files, all green. See README's "Visual configurator" section for exact
current assertion counts.
