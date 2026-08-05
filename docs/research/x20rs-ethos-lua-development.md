# FrSky Tandem X20RS — ETHOS Lua Scripting Development Reference

> Purpose: give Claude Code a complete working understanding of custom Lua development for the FrSky Tandem X20RS transmitter — the platform, the API, what's possible, the constraints, and where the authoritative docs live.
> Target hardware: **FrSky Tandem X20RS**. Last researched: August 2026.

---

## 1. The platform — read this first

The X20RS runs **FrSky ETHOS**, not OpenTX or EdgeTX. This matters enormously:

- **Most "FrSky Lua" tutorials online are for OpenTX/EdgeTX (Taranis-era radios) and DO NOT APPLY.** The two systems have completely incompatible Lua APIs. There is no `getValue()`, no `/SCRIPTS/TELEMETRY/`, no mixer-script `input`/`output` tables on ETHOS. Any code, tutorial, or Stack Overflow answer that uses those is for the wrong OS — discard it.
- ETHOS embeds **Lua 5.4.3** with a restricted library set (base, string, table, math + ETHOS namespaces). No networking, no full `os`/`io`, no threads.
- ETHOS is closed source but has an official Lua reference guide and an active feedback/issue repo (see §8). The API evolves with each ETHOS release, so always check the target firmware version.
- **Versioning changed in 2026**: FrSky moved from 1.x numbering (1.5, 1.6.x) to **year-based numbering (26.x)** — the first digits are the release year, the rest the sequence. 1.6.x and 26.x lines coexisted during the transition; FrSky recommends 26.x+ for the latest features. Note one behavioral change: in ETHOS 26.X channels are assigned left-to-right (previously right-to-left) — matters for wizards and docs. When Claude Code checks `system.getVersion()`, expect either scheme depending on what's installed.

### X20RS hardware relevant to Lua development

| Property | Value |
|---|---|
| OS | ETHOS (keep it current; Lua API gains features per release) |
| Display | **800×480** color touchscreen, high brightness — touch events available to Lua |
| Storage | 8GB built-in flash + microSD slot; scripts, sounds, bitmaps live here |
| RF | TD-ISRM RS internal module: 900M/2.4G dual-band TD mode, dual-2.4G TW mode, ACCESS, ACCST D16; up to 24 channels; Lite external module bay (ELRS/Crossfire modules possible) |
| Audio | Speaker + digital amp, **TTS (text-to-speech)** engine, WAV playback |
| Haptics | Yes — including independent left/right gimbal-side vibration |
| Sensors | Built-in 6-axis gyro; S.Port connector; full FrSky telemetry ecosystem |
| Input | Touch + rotary/keys, 6 front custom buttons, 2 rear momentary buttons |

Everything below is the ETHOS Lua model. When generating code, target the user's installed ETHOS version (ask, or have them check System → Info) and note the minimum version in the script header.

---

## 2. Script model: everything is registered

An ETHOS Lua script is a folder on the storage: `/scripts/<yourscript>/main.lua` (plus optional icon `.png`, libs, assets). `main.lua` defines an `init()` function that **registers** one or more components with the OS:

| Registration | What it creates | Where the user sees it |
|---|---|---|
| `system.registerWidget{...}` | A screen widget | Added to any model screen zone; the workhorse script type |
| `system.registerSystemTool{...}` | A full-screen "app"/tool | System menu (this is how Rotorflight/iNav suites appear) |
| `system.registerSource{...}` | A custom computed source/value | Enabled per-model under Model → Lua; then usable anywhere a source is accepted (mixes, logic switches, displays) — ETHOS's answer to OpenTX "mixer scripts" |
| `system.registerLayout{...}` | A custom screen layout | Screen layout picker |
| `system.registerCrossfireModule` / `registerElrsModule` / `registerGhostModule` / `registerMultimoduleProtocol` | RF-module integration | Deep protocol-level tools |

One script folder can register several components (e.g. a source + a system tool that configures it).

### 2.1 Widget skeleton (the most common script)

```lua
-- /scripts/mywidget/main.lua  (ETHOS >= 1.5)
local function create()
  -- build and return the widget state table
  return { source = nil, value = nil, color = lcd.themeColor(THEME_DEFAULT_COLOR) }
end

local function wakeup(widget)
  -- periodic background tick: do data work here, NOT drawing
  if widget.source == nil then
    widget.source = system.getSource("Voltage")   -- fetch lazily; may be nil in create()
  end
  if widget.source then
    local v = widget.source:value()
    if v ~= widget.value then
      widget.value = v
      lcd.invalidate()          -- request a repaint only when something changed
    end
  end
end

local function paint(widget)
  local w, h = lcd.getWindowSize()
  lcd.font(FONT_XL)
  lcd.color(widget.color)
  if widget.value then
    lcd.drawNumber(w / 2, h / 2, widget.value, nil, 2, CENTERED)  -- varies by version; check LuaDoc
  else
    lcd.drawText(w / 2, h / 2, "--", CENTERED)
  end
end

local function configure(widget)
  -- build the widget's settings form using the form.* API
  local line = form.addLine("Source")
  form.addSourceField(line, nil,
    function() return widget.source end,
    function(value) widget.source = value end)
end

-- persistence of configuration into the model file
local function read(widget)  widget.source = storage.read("source") end
local function write(widget) storage.write("source", widget.source) end

local function event(widget, category, value, x, y)
  -- keys/touch — only delivered when the widget is focused / full-screen
  return false
end

local function init()
  system.registerWidget({
    key = "mywdgt",            -- unique, max ~7 chars, lowercase
    name = "My Widget",
    create = create,
    wakeup = wakeup,
    paint = paint,
    configure = configure,
    read = read,
    write = write,
    event = event,
    persistent = false,
  })
end

return { init = init }
```

Lifecycle notes (learned the hard way by the community):
- `create()` runs before Lua sources/telemetry are fully initialized → `system.getSource()` there may return nil. **Fetch sources lazily in `wakeup()`.**
- Do computation in `wakeup()`, drawing only in `paint()`, and call `lcd.invalidate()` to trigger repaints — don't repaint every tick.
- `event()` fires only when the widget has focus or is full-screen; system keys (SYS/MDL/DISP) keep their OS bindings.
- `storage.read/write` is per-widget-instance persistence tied to the model; historically unavailable in system tools/sources (improved in later ETHOS versions — verify against the installed version).

### 2.2 System tool skeleton

```lua
local function init()
  system.registerSystemTool({
    name = "My Tool",
    icon = lcd.loadMask("/scripts/mytool/icon.png"),
    create = create,     -- same shape as widget: create/wakeup/paint/event
    wakeup = wakeup,
    event = event,
    paint = paint,
  })
end
return { init = init }
```
System tools get the full 800×480 screen and are ideal for configuration apps, wizards, and anything needing multi-page navigation. Note: a short EXIT press closes the tool by default; use `system.exit()` and careful event handling for custom navigation.

### 2.3 Custom source skeleton

```lua
local function init()
  system.registerSource({
    key = "mysrc",
    name = "My Source",
    init = sourceInit,
    wakeup = function(source)
      source:value(computeSomething())   -- publish the computed value
    end,
  })
end
return { init = init }
```
The user must enable it under **Model → Lua** before it appears as a selectable source. For configurable "mixing" logic, pair a registered source with a registerSystemTool settings app — this is the accepted ETHOS pattern (more code than an OpenTX mixer script, but the result integrates natively).

---

## 3. Key API surface

Authoritative reference: the **Ethos Lua reference guide** (Doxygen-style; ships with Ethos Suite and is hosted on frsky-rc.com, mirrored at https://lua.hobby4life.nl). Main namespaces/classes:

**`system`** — `getSource{...}` / `getSource("name")`, `getVersion()`, `playFile(path)`, `playNumber(value, unit)`, `playTone(freq, len, pause)`, `playHaptic(...)`, `listFiles(dir)`, `exit()`, `killEvents(...)`, `resetBacklightTimeout()`, `compile(path)` (→ `.luac`), locale/voice queries, all the `register*` functions.

**`Source` class** — obtained via `system.getSource`. Methods: `:value()` (read; also `:value(x)` to **set** Lua sources, Vars, and telemetry sensors), `:name()`, `:unit()`, `:stringValue()`, `:stringUnit()`, `:min()`, `:max()`, `:state()`, `:reset()`. Options for compound sources, e.g. `system.getSource({name="GPS", options=OPTION_LATITUDE})`. This is the single doorway to sticks, switches, channels, telemetry, timers, logic switches, vars — everything.

**`lcd`** — `font(FONT_*)`, `color(...)`, `RGB(r,g,b)`, `themeColor(...)`, `drawText`, `drawNumber`, `drawLine`, `drawRectangle`, `drawFilledRectangle`, `drawCircle`, `drawBitmap`, `loadMask`, `getWindowSize()`, `setClipping(...)`, `invalidate()`. Widgets draw in local window coordinates of their zone; full-screen widgets and system tools get the whole 800×480.

**`form`** — native settings UI: `form.addLine(title)`, then `addNumberField`, `addChoiceField`, `addSourceField`, `addSwitchField`, `addTextField`, `addBooleanField`, `addStaticText`, buttons, etc., each taking getter/setter closures. Used in `configure()` and inside system tools; produces UI indistinguishable from built-in ETHOS pages. `NumberEdit` objects support `:suffix()`, `:step()`, min/max.

**`storage`** — `storage.read(key)` / `storage.write(key, value)` for widget config persistence (model-scoped).

**Telemetry & comms** — `LuaSensor` class: create custom telemetry sensors visible system-wide, and `requestParameter`/`writeParameter`/`rxIdx` for **forward programming** ACCESS/TD/TW receivers. `SportSerial` / `LuaSportFrame`: raw S.Port frame push/pop for talking to flight controllers and sensors (this is how Rotorflight/Betaflight/ArduPilot config-over-the-link works). Crossfire/ELRS/Ghost module APIs for CRSF-based links via the external Lite bay.

**Other classes** — `Timer` (`:start()`, `:value()`, `:resetCondition()`), `Curve` (`:smooth()`, `:type()`, `:weight()`), `Bitmap` (`:width()`), `model.name()` get/set, `os.clock`-style timing per ETHOS docs.

Audio note specific to X20RS: it has hardware **TTS** — ETHOS can speak generated text, and Lua's play functions plus ETHOS voice generation make rich audio feedback easy (voice callouts of any computed value).

---

## 4. What custom code can do on the X20RS

- **Telemetry dashboards**: multi-zone or full-screen 800×480 touch widgets — gauges, artificial horizons, GPS/maps, battery/fuel monitors, flight logs. (Yaapu's ArduPilot telemetry and the iNav/Betaflight/Rotorflight ETHOS suites are existence proofs of very large apps.)
- **Audio & haptics**: voice callouts (numbers, units, files, TTS-generated speech), tones, vibration alerts — including per-side gimbal haptics.
- **Computed/virtual sensors**: publish derived values (mAh per cell, efficiency, custom alarms) as real ETHOS sensors usable in logic switches and alerts.
- **Custom sources**: computed control values usable in mixes and logic (the "custom mixing" path — with the caveat in §5).
- **Configure hardware over the RF link**: ACCESS/TD/TW receiver forward programming, flight-controller tuning (PIDs, rates, filters, VTX) via S.Port/F.Port or CRSF/ELRS through the module bay.
- **Full-screen apps/tools**: setup wizards, checklists, games, log analyzers — native-looking forms UI, touch-driven, launched from the System menu.
- **Custom layouts and themes** for model screens.

## What it cannot / must not do

- **No flight-critical control in Lua.** ETHOS kills scripts that error or overrun; native mixes/logic must always be the safety net. Design any Lua source so its failure degrades gracefully.
- No network/Bluetooth/USB host access from Lua; no arbitrary filesystem or OS access; no threads; restricted stdlib.
- CPU/memory budgets are real: keep `wakeup()` cheap, avoid per-tick allocations and string churn, repaint only on `lcd.invalidate()`.
- EdgeTX/OpenTX scripts will not run — porting is a rewrite.

---

## 5. Development workflow

1. **Install FrSky Ethos Suite** (Windows/macOS desktop app, from frsky-rc.com → ETHOS downloads). It provides:
   - the **ETHOS simulator** (test scripts without the radio),
   - **Lua development tools** including "Install Lua Scripts" (installs a zip straight to the connected radio),
   - firmware updates and SD/flash content management.
2. Write the script as `/scripts/<name>/main.lua` (+ `icon.png`, any `lib/*.lua` you `dofile`/require per ETHOS conventions).
3. Test in the simulator first: `print()` output appears in the Suite's debug console; simulate sources/telemetry there.
4. Copy to the radio: USB-C (radio appears as mass storage — choose the internal flash or SD) or via Ethos Suite's installer.
5. Activate on the radio: widgets → add to a screen zone; tools → System menu; sources → Model → Lua → enable.
6. Optionally precompile (`system.compile` / Suite tooling → `.luac`) for faster startup on large scripts.

Debugging tips: log with `print()`, guard everything version-dependent with `system.getVersion()`, and when a widget shows nothing, check whether `getSource` returned nil (initialization order) before suspecting the draw code.

---

## 6. Reference projects to study (all ETHOS, all on GitHub)

| Project | Why it's useful |
|---|---|
| `ccifra/awesome-frsky-ethos` | Curated index of the whole ETHOS Lua ecosystem — start here |
| `rotorflight/rotorflight-lua-ethos` + `rfsuite` | Large production system-tool app: forms, paging, S.Port/CRSF comms, FC configuration |
| `iNavFlight/ETHOS-Telemetry-Dashboard`, `robthomson/inav-ethos-suite`, `robthomson/betaflight-ethos-suite` | Full telemetry dashboards + config suites |
| `yaapu/FrskyTelemetryScript` (ETHOS branch) | ArduPilot telemetry app — advanced drawing and passthrough telemetry decoding |
| `vprheli/ETHOS-Lua` | Many clean standalone widgets, shared `utils.lua` library pattern, multilingual |
| `aviat40/ETHOS-Lua` | Minimal X20-family widget examples — good first read |
| `frankiearzu/DSMTools` | Spektrum forward-programming tool (protocol work over the link) |

---

## 7. Known gotchas (from FrSky's feedback repo & community)

- `system.getSource()` returns nil if called too early (widget `create()` before source init) → fetch in `wakeup()`.
- Registered sources are **off by default**; the user must enable them per model (Model → Lua). Tell users this in install docs.
- `storage.*` scope: reliable in widgets; verify availability in system tools/sources on the installed ETHOS version.
- Event delivery: widgets must be focused/full-screen to receive `event()`; some hardware keys are OS-reserved.
- Short-press EXIT closes system tools; plan navigation accordingly.
- API churn between ETHOS minor versions is significant — a script's README should state its minimum ETHOS version, and Claude Code should check the ETHOS changelog when a documented call misbehaves.

---

## 8. Authoritative sources

- **ETHOS Lua reference guide** (official, Doxygen): https://www.frsky-rc.com/wp-content/uploads/Downloads/EthosSuite/LuaDoc/index.html ; community mirror: https://lua.hobby4life.nl
  - ⚠️ **Both sites block automated fetching (robots.txt)** — AI tools cannot retrieve these pages directly. **Vendor the docs into the project instead**: the LuaDoc is plain static Doxygen HTML — save the relevant pages from a browser (or use Ethos Suite, which bundles the Lua documentation offline) into e.g. `docs/luadoc/` in the repo, so Claude Code can read exact API signatures from disk. Prioritize saving: `index.html`, `namespacesystem.html`, `namespaceform.html`, `namespacelcd.html`, `classSource.html`, plus the widget/storage/timer/serial class pages. Web-search snippets can fill occasional gaps, but local files are the reliable path.
- **ETHOS-Feedback-Community**: https://github.com/FrSkyRC/ETHOS-Feedback-Community — changelogs, Lua bug reports, design discussions; the best source for version-specific behavior
- **FrSky ETHOS downloads** (Suite, firmware, manuals): https://www.frsky-rc.com → ETHOS
- **X20R/X20RS manual** (hardware): frsky-rc.com → Downloads → Manual → TANDEM X20R
- **awesome-frsky-ethos**: https://github.com/ccifra/awesome-frsky-ethos
- Community: FrSky ETHOS Facebook groups, RCGroups ETHOS threads, Rotorflight/iNav Discords

---

## 9. Standing instructions for Claude Code

1. **Target = X20RS on ETHOS.** Reject/rewrite any OpenTX/EdgeTX-style code (`getValue`, `/SCRIPTS/TELEMETRY/`, mixer `input`/`output` tables) — it will not run.
2. **Ask for the installed ETHOS version** before using newer APIs; state the minimum version in the script header comment.
3. **Verify API signatures against the locally vendored LuaDoc** (see §8 — the online docs block automated fetching, so read them from `docs/luadoc/` in the repo) rather than guessing — draw-call parameter orders and form-field signatures vary between versions.
4. **Structure**: one folder per script under `/scripts/`, `main.lua` returning `{ init = init }`, registration inside `init()`, unique short lowercase `key`.
5. **Lifecycle discipline**: lazy `getSource` in `wakeup()`; compute in `wakeup()`, draw in `paint()`, repaint via `lcd.invalidate()`; persist config with `storage` + `read`/`write` handlers; build settings UIs with `form.*`, not hand-drawn menus.
6. **Performance**: no blocking loops; minimal allocations per tick; consider `.luac` compilation for large scripts.
7. **Safety**: never route primary control exclusively through Lua; document fallback behavior for any registered source used in mixing.
8. **Deliverables** for every script: file tree, install steps (Ethos Suite installer or USB copy), activation steps (add widget / System menu / Model→Lua enable), and simulator test instructions.

---

## 10. macOS development & simulator workflow

Ethos Suite runs natively on macOS and includes the ETHOS **simulator** — you can develop and preview everything on the Mac before touching the radio.

1. **Install Ethos Suite for macOS** (frsky-rc.com → ETHOS downloads). The Suite bundles: the simulator (selectable per radio model — pick **X20-family** to get the correct 800×480 screen, keys, and touch), the **Lua Development tools** (script installer, debug console), firmware/DFU tooling, a **Log viewer** (drag/zoom charts of telemetry logs), and a **Lua Library** (script install with manifest support and version history). The simulator remembers the last selected release and protocol, so you can pin it to the same ETHOS version as the radio.
2. **Simulate first**: point the simulator at a local folder acting as radio storage, with your script at `scripts/<name>/main.lua`. `print()` output appears in the debug console. Fake stick/switch/telemetry sources in the simulator to exercise the widget. Note there is no hot-reload — restart the sim (or use its Lua reload if the installed version has one) after edits.
3. **Deploy**: connect the X20RS via USB-C, choose "Ethos Suite" mode on the radio, then in the Suite use Lua Development tools → **Install Lua Scripts** (zip or folder), or just copy files to the mounted RADIO volume in Finder.
4. **Known macOS quirk**: after starting/stopping Lua debugging, the radio's BOOT/RADIO volumes sometimes fail to remount (reported on macOS Sequoia). Fix: `diskutil list` + manual mount, or restart the Mac. Not your script's fault.
5. **Simulator fidelity caveat**: event handling (key repeat constants, rotary events, focus timing) has historically differed slightly between simulator and real firmware. Always do a final pass on the physical radio.
6. For a grown-up multi-file project structure with scripted deployment (VS Code tasks, Python-based push-to-radio, prebuilt macOS updater), study `rotorflight/rotorflight-lua-ethos-suite` — its `docs/dev-environment.md` is the best public example of a professional ETHOS Lua dev setup.

---

## 11. Building a feature-rich touch app (buttons, pages, dialogs)

The X20RS touchscreen plus ETHOS's `form` namespace makes proper multi-page touch apps possible. Two complementary approaches — most large apps use both:

### 11.1 Native `form` UI (recommended for controls)

The `form` namespace builds ETHOS-native UI and handles touch/focus/rendering for you:

- **Buttons**: `form.addButton(line, rect, {text="Fire", icon=..., paint=function() end, press=function() ... end})` — the `press` callback is your action trigger; `paint` allows custom button rendering.
- **Fields**: `addNumberField`, `addChoiceField` (dropdowns), `addSourceField`, `addSwitchField`, `addTextField`, `addBooleanField` (toggles), `addColorField` (color picker!), `addFileField` (file picker, e.g. for audio), `addStaticText`, `addLine`.
- **Structure**: `form.addLine(title)` rows; **expansion panels** (`form.addExpansionPanel`) for collapsible sections; `form.clear()` to rebuild the form — **rebuilding the form on navigation is the standard paging pattern** (state machine: `page = "main" | "arm" | "telemetry"`, `buildPage(widget)` clears and reconstructs).
- **Dialogs**: `form.openDialog{title=..., message=..., buttons={{label="OK", action=function() end}, ...}}` for confirmations (use for anything destructive on the robot!) and `form.openProgressDialog` for long operations (this is what firmware-flashing and FC-config tools use).
- Forms work inside `configure()` (widget settings), inside **system tools** (full-screen apps), and increasingly inside full-screen widgets on recent ETHOS versions — check the installed version's LuaDoc for `form.create` availability in widget context.

### 11.2 Hand-drawn touch UI (recommended for dashboards)

For a custom look, draw the whole screen in `paint()` and hit-test touches in `event()`:

```lua
-- inside event(widget, category, value, x, y)
if category == EVT_TOUCH and value == TOUCH_START then   -- names vary by version; verify in LuaDoc
  for _, btn in ipairs(widget.buttons) do
    if x >= btn.x and x < btn.x + btn.w and y >= btn.y and y < btn.y + btn.h then
      btn.press(widget)
      system.playHaptic(...)          -- tactile feedback sells the button press
      widget.pressedBtn = btn         -- draw it "pressed" in next paint
      lcd.invalidate()
      return true                     -- consume the event
    end
  end
end
```

Draw buttons in `paint()` as filled rounded rectangles + icon masks + labels; keep a `pressed` visual state. Pages are then just a `widget.page` variable switching which draw/hit-test table is active, with a tab bar drawn along one edge.

### 11.3 Touch/focus gotchas (community-verified)

- Widgets receive `event()` **only when focused or full-screen**. In zone mode, focus is gained by rotary/ENTER and times out after a few seconds — for a touch app, run **full-screen** (user double-taps the widget or you design it as a system tool).
- In full-screen widgets, the first tap may only *focus*; and ETHOS reserves **double-tap to open widget configuration** — an ongoing pain point (open issue) for full-screen touch apps. Mitigations: consume `TOUCH_START` and return `true`; keep interactive hotspots away from rapid double-tap patterns; or ship the app as a **registerSystemTool** instead, which owns the screen without the widget-config double-tap behavior. **For a robot control panel, a system tool is usually the better container**; a companion widget can show glanceable telemetry on the model screen.
- Short EXIT press closes system tools by default (use `system.exit()` deliberately; design navigation so EXIT = "back" via your own page stack where the version allows event interception).
- Key/touch constants (`KEY_ENTER_*`, `TOUCH_*`, rotary events) are version-sensitive — always verify names against the LuaDoc for the installed ETHOS.

### 11.4 Triggering actions on the robot

The radio's job is to change what goes over the RF link. From Lua, the clean paths are:

1. **Buttons set ETHOS Vars / Lua source values** → `mySource:value(x)` (Source objects can *set* Vars, Lua sources, and telemetry sensors). Map those Vars/sources into the model's **mixes** so they drive channels the robot's receiver outputs (or the FC interprets). This is the safest pattern: your Lua only *feeds* the native mixer; if the script dies, native mixing still rules. With 24 channels available on the X20RS there is plenty of room for command channels (momentary pulses, mode selectors as multi-position values, etc.).
2. **Custom S.Port frames** via `SportSerial`/`LuaSportFrame` push/pop — for a robot with an FrSky receiver + a microcontroller listening on S.Port, you can implement a bidirectional command/ack protocol (this is exactly how FC configuration tools work). Robot→radio data comes back as telemetry sensors (readable via `getSource`, displayable, alarm-able).
3. **CRSF/ELRS** via the registered module APIs if the robot uses an ELRS link through the Lite bay.
4. **Confirmation UX**: wrap dangerous actions (arm, e-stop release) in `form.openDialog` confirmations + distinct haptic/audio cues; use latched visual state so the operator always sees the commanded mode.

### 11.5 Making it look great

- **Theme integration**: use `lcd.themeColor(...)` constants rather than hard-coded colors so the app follows the user's ETHOS theme (26.x expanded theming; the manual now documents "Alternative Lua display themes"). Offer a dark/light-aware palette.
- **Icons/masks**: `lcd.loadMask("icon.png")` renders monochrome masks tinted with the current color — the native ETHOS look. Ship a consistent icon set (48–64 px works well at 800×480).
- **Typography**: use the `FONT_*` sizes deliberately — big numeric readouts (`FONT_XXL`) for primary telemetry, small caps labels above them; align with `CENTERED`/`RIGHT` flags.
- **Layout**: design on an 8px grid for the 800×480 canvas; rounded filled rectangles as cards; thin separator lines in a muted theme color; consistent margins. Fingers need ≥ 60×60 px touch targets.
- **Motion/feedback**: pressed-state colors, `system.playHaptic` on every accepted touch, `playTone`/voice for state changes (the X20RS TTS can announce anything: "Gripper closed").
- **Study the state of the art**: Rotorflight's `rfsuite` 2.3.0 added a full **dashboard system with selectable themes** and ETHOS 26 theme integration — it's the best open-source reference for polished multi-page ETHOS UI, careful memory management (lazy loading, cache clearing), and background tasks. Steal its architecture patterns liberally.
- **Performance = polish**: repaint only on `lcd.invalidate()`; precompute layouts in `create()`/page-switch, not per-paint; avoid per-frame allocations. A UI that never stutters *feels* premium.

---

## 12. 3D wireframe rendering / "digital twin" display

There is **no 3D engine, mesh loader, or URDF support** in ETHOS Lua — `lcd` is strictly 2D. But a software **wireframe renderer** is feasible and effective for showing the robot's live pose:

**Approach** (all offline heavy-lifting on the Mac, all runtime work trivial):
1. **Offline (Mac, Python)**: parse the URDF / CAD model, decimate to a low-poly wireframe hull (target **30–100 vertices**, similar edge count), and bake it to a plain Lua table shipped in the script folder:
   ```lua
   -- model.lua (generated)
   return {
     verts = { {1.0, 0.0, 0.2}, ... },   -- metres, model frame
     edges = { {1,2}, {2,3}, ... },      -- 1-based vertex indices
     links = { base = {verts={...}, edges={...}, origin={...}}, arm = {...} }  -- optional, per-link for articulation
   }
   ```
2. **Runtime (radio)**: each cycle — read attitude/joint values from telemetry sources → rotate vertices (precomputed sin/cos per frame, rotation applied in-place into a reused buffer table — **zero allocations per frame**) → simple perspective or orthographic projection → `lcd.drawLine` the edges. Repaint via `lcd.invalidate()` only when pose changed beyond a threshold (e.g. >0.5°).
3. **Articulation**: for a simple kinematic chain (few links), apply per-link transforms from joint-state telemetry before the global pose transform. A full articulated robot from raw URDF joints is at the edge of the budget — keep chains short and links coarse.

**Expectations**: ~5–15 fps for a simple model on the radio — fine for a pose indicator, not for animation showpieces. Precedent: Yaapu's telemetry script draws synthetic attitude/horizon displays from live telemetry — same math, simpler geometry. Develop the renderer entirely in the Mac simulator with faked pitch/roll sources first.

**Anti-goals**: don't attempt mesh shading, hidden-line removal beyond trivial backface culling, texture, or per-frame table creation. If a rich textured/physics twin is wanted, run it on the Mac/tablet consuming the same telemetry and keep the radio view as wireframe + numbers.

---

## 13. Recommended architecture for "robot control app" (the target project)

```
/scripts/robotctl/
  main.lua          -- init(): registerSystemTool (the app) + registerWidget (glanceable telem)
  ui/pages.lua      -- page state machine, form builders or draw/hit-test tables per page
  ui/theme.lua      -- palette derived from lcd.themeColor + spacing constants
  ui/components.lua -- button, card, gauge, tab-bar draw helpers
  comms.lua         -- command layer: set Vars/sources; optional SportSerial protocol + ack tracking
  telem.lua         -- source acquisition (lazy), smoothing, alarm thresholds
  model3d.lua       -- generated wireframe data (from URDF, via offline tool)
  render3d.lua      -- transform/project/draw, allocation-free
  icons/*.png       -- mask icons
```

Design rules Claude Code should follow for this app:
1. System tool = main container (full screen, owns navigation); widget = passive dashboard tile.
2. All state in one table passed everywhere; `wakeup()` updates data + decides `lcd.invalidate()`; `paint()` only draws; `event()` only routes input.
3. Every robot-affecting action: confirm-or-latch pattern + haptic + voice/TTS announcement; commands flow through ETHOS Vars/sources into native mixes wherever possible (fail-safe by construction).
4. Page changes rebuild UI (`form.clear()` + rebuild, or swap draw tables) — never keep dead fields around.
5. Version-guard every API against the installed ETHOS (`system.getVersion()`), verify constants/signatures in the LuaDoc for that version, and state the minimum ETHOS (recommend 26.x) in the header.
6. Test loop: Mac simulator (X20 target, matching ETHOS release) → physical X20RS sanity pass → bench-test with robot powered but drivetrain disabled before any live run.

---

## 14. Sending many button commands over SBUS: channel value band encoding

The robot link is SBUS: **16 proportional channels, 11-bit values (0–2047), one frame every ~9 ms**, plus frame-lost/failsafe flags. Touchscreen buttons (across any number of UI pages) are multiplexed onto one or two "command channels" by encoding each command as a distinct value band — the same technique used by RC sound modules (e.g. Benedini TBS Mini) and droid-builder controllers.

### Protocol design

- **One command channel** (e.g. CH8). Reserve a wide **idle band** (e.g. channel center). Assign each button a unique command ID mapped to a band. With 2048 steps, 32 commands with ~60-step guard bands is very robust; 100+ possible if needed.
- **Pulse semantics**: pressing a button sets the channel to the command's value for ~150 ms (≈15 SBUS frames), then returns to idle. Robot fires the command **edge-triggered on idle→band→idle** — held values never repeat-fire.
- **Optional argument channel**: a second channel carries a parameter while the command is asserted ("set gripper: 40%"). Latching state (mode selectors) can instead hold a band continuously on its own channel.
- **Safety-critical commands (arm/disarm, e-stop) do NOT go through the touch multiplexer** — dedicate a separate channel driven by a physical switch via native ETHOS logic only.

### Radio side (ETHOS Lua)

1. Define one ETHOS **Var** (or registered Lua source) as the command value; mix it to the command channel natively. Lua only sets the Var (`source:value(x)`) — the native mixer drives the link, so a killed script leaves the channel at idle.
2. Button `press` callback: look up command ID → set Var to band-center value → start a Timer/wakeup countdown → on expiry set Var back to idle. Queue commands if a second button is hit during a pulse (never overlap two non-idle values).
3. UI feedback: pressed state + haptic on send; if the robot echoes an ack via telemetry (custom sensor value = last command ID executed), display confirmed/unconfirmed state per button.
4. Scaling note: ETHOS mixes work in percent; -100..+100% spans the channel range. Precompute each command's percent value from its band center; verify actual output values in the ETHOS channel monitor.

### Robot side (MCU decoding SBUS)

- Parse SBUS frames; **ignore all commands while failsafe/frame-lost flags are set**; configure the receiver's failsafe to output the idle value on command channels.
- Band decode with **hysteresis**, and require the value stable within one band for **several consecutive frames (~50–100 ms)** before accepting.
- State machine: IDLE → CANDIDATE(band, count) → EXECUTE on threshold → wait for return to idle before accepting the next command.
- Optionally ack by pushing the executed command ID back as a telemetry value (S.Port custom sensor or CRSF telemetry), enabling closed-loop UI on the radio.

### Why not "just more channels"?

With 24 TX channels / 16 on SBUS you could dedicate one channel per function for a handful of actions — fine for small setups and simpler to debug. Band encoding wins when button count exceeds spare channels, when commands are naturally momentary events, or when you want the UI (pages of buttons) decoupled from channel budget. Both can coexist: dedicated channels for axes + safety, one band-encoded channel for the button grid.

---

## 15. The Kyber Control System & Kyberpad (the target ecosystem)

The robot runs the **Kyber Control System** (docs: https://stefe2.github.io/kyber-doc/): an ESP32-based main board with SBUS input (**SBUS16 and SBUS24** supported), DFPlayer Mini MP3 sound playback, dual Pololu **Maestro** servo controllers (up to 48 servos), Marcduino integration, WiFi config web interface, random sound/animation modes, and emergency-stop functionality. Up to **45 configurable buttons (3 pads × 15)**. Firmware v159+ per current manual.

An existing ETHOS Lua app, **Kyberpad** (by Stéphane Beaulieu, X20-family supported, requires latest ETHOS firmware; distributed by the author — stefebeaulieu@gmail.com), already implements the radio side. **It is the reference implementation and compatibility target for any custom script.** Its architecture — which independently validates §11/§13/§14 of this document:

- **Full-screen ETHOS widget** (3 rows × 5 buttons per page, per-button label/FG/BG color, haptic-on-press option) + a **registered Lua Source** (consolidated into the main script since v1.0). The user enables the source under **Model → Lua**.
- **Output path**: a **Free Mix** with the LUA source as input, assigned to a chosen output channel (1–16 SBUS16 / 1–24 SBUS24). Lua sets the source value; the native mixer drives the channel — exactly the fail-safe pattern in §11.4/§14.
- **Encoding**: each button asserts a distinct **PWM value** on that one channel; a configurable **release-state value** = the idle band. Values are user-editable per button (defaults normally fine). A **debug option displays the pressed button's value/percent on screen** — use it to verify band mapping end-to-end.
- **Page selection is NOT value-encoded**: a physical toggle (configurable 2- or 3-position) on its own mix/channel selects the active pad (15/30/45 buttons). The Kyber board decodes pad-switch channel + button-value channel together.
- **Safety separated**: Drive Enable/Disable is its own toggle/channel (replaced the WiFi toggle in v2.0), not a touch button — consistent with §14's rule.
- **Status bar**: page number, drive state, random-toggle position, version, debug info, dual battery voltage from telemetry with configurable Low/Critical thresholds.

### Engineering lessons from Kyberpad's changelog (apply to any script for this radio)

- Localize ALL globals (icons, dialogs, bitmaps) — globals leak across widget instances.
- Conditional/lazy icon loading (size-gated); nil-check every source and icon array before use.
- Wrap file IO: always `file:close()`, use a safe-open wrapper, add error handling on config read/write.
- Extract magic numbers (PWM values, channels, dimensions, event codes) into a CONSTANTS table.
- Persist config keyed by **model path, not model name** (cloned models share names).
- Provide config-file **migration** between script versions; back up config before upgrades.
- Structure `wakeup()` around small helper functions (e.g. a checkSourceValue helper) — keep the tick cheap.

### Implications for the custom app

1. **Interoperate, don't reinvent**: match Kyber's expected channel semantics (button-value channel with release/idle value + pad-select channel + drive-enable channel). Get the actual expected per-button values from a working Kyberpad config or the Kyber board's configuration web UI, and use Kyberpad's debug display + ETHOS channel monitor to verify.
2. Custom features (telemetry pages, 3D pose view, sequences/macros, ack display) layer on top of that same output contract — the Kyber board doesn't care which Lua script generated the values.
3. If extending rather than replacing Kyberpad, respect its config file location/format and version-migration behavior.

---

## 16. Droidix — product vision & feature roadmap

The app is named **Droidix** (suggested widget/tool key: `droidix`). It is a droid performance console for the Kyber Control System — not just a button pad. Claude Code should design the architecture (§13) so the following features can be added incrementally without rework.

### Phase 1 — Core (Kyberpad parity + polish)
- Paged touch button grid speaking the Kyber channel contract (§14/§15): button-value channel + pad-select + drive-enable kept on physical switches.
- Themed UI per §11.5 (themeColor palette, icon masks, ≥60px targets, pressed states, per-button haptic).
- Status strip: dual battery gauges with Low/Critical thresholds, RSSI, drive state, active page, session timer.
- **TTS voice feedback** via system audio: announce state changes ("Drive enabled", "Battery two low", "Page three") so the operator never needs to look down. Make announcements a per-event toggle in config.
- **Boot sequence**: on create/open, show the Droidix identity while genuinely checking link + telemetry + config, then a TTS "Droidix online" — theater backed by a real preflight check.

### Phase 2 — Performance features
- **Scene buttons (sequencer)**: a scene = ordered list of {command, delay} steps executed by the `wakeup()` tick (non-blocking state machine — never sleep/loop). Scenes stored in config; a scene-editor page chains existing buttons with delays. Design the command layer (§13 comms.lua) so single presses and sequenced steps share one code path.
- **Voice countdown option** per scene (TTS "three, two, one" before firing) for photo poses.
- **Crowd mode**: a page of 5 oversized buttons with distinct haptic patterns for eyes-free operation.
- **Mood selector**: Happy/Sassy/Alarmed/Sleepy states that bias which random-mode or sound-group commands the app favors.
- **Panic pose**: one always-visible button that fires a safe, charming idle scene (the theatrical inverse of e-stop; the real e-stop stays physical).

### Phase 3 — Operator intelligence
- **Command history ribbon**: last N commands as tappable repeat chips.
- **Self-building favorites**: persist per-button press counts (storage), offer an auto-populated favorites page.
- **Ack lights**: requires robot-side telemetry echo (Kyber/ESP32 pushes last-executed command ID as a telemetry value). Buttons flash confirmed/unconfirmed; unacked commands surface a subtle warning. Design comms.lua with an ack-tracking hook from day one even if the echo arrives later.
- **Show log / odometer**: sessions, runtime, command counts, low-battery events → storage; stats page to browse.

### Phase 4 — Delight
- **Hidden page** unlocked by a button sequence (chaos/rude sounds).
- **Glyph label mode**: alternate bitmap-mask font (droid-glyph aesthetic) for button labels — config toggle.
- **Guest mode**: locked-down profile (no drive commands, capped volume, whitelisted buttons), engaged by a physical switch so touch cannot unlock it.
- **Droid silhouette status view**: stylized droid graphic with regions that glow when their commands fire (dome/body/feet); upgrade path to the §12 wireframe renderer with live dome-position telemetry if feedback exists.

### Architectural implications (design these in from the start)
1. **One command pipeline**: press → command queue → channel assertion → (optional) ack tracking. Buttons, scenes, history-repeat, and crowd mode all feed the same queue; the queue enforces §14 pulse timing and no-overlap rules.
2. **Event bus for announcements**: state changes emit events; TTS, haptics, and log subscribe. Keeps voice/log features one-liners to extend.
3. **Config schema versioned from v1** (Kyberpad's migration lesson, §15) — keyed by model path; include press-count stats and scenes in the schema early.
4. **All timing via the wakeup tick** (tick-driven state machines with timestamps): sequences, countdowns, boot animation, button pulse timers. Never block.
5. **Safety invariants**: drive-enable, e-stop, and guest-mode lock live on physical switches/native logic only; Droidix reflects but never overrides them; any Lua failure leaves all command channels at idle by construction.
