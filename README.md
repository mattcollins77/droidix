# Droidix for FrSky

A touchscreen control console for your droid.

Droidix turns an FrSky transmitter into a proper performance panel: pages of
labelled buttons for sounds, moves and moods, momentary and held states,
proportional sliders, live telemetry in the status bar — and a visual editor
that lays it all out and copies it to the radio in one click. Driving stays on
the sticks, exactly as it was.

Built for a BD-1-style droid, useful for any robot that can take commands over
a spare pair of RC channels.

![The Droidix console running on an X20RS](docs/images/console-sounds.png)

> ### ⚠️ Early days — use with care
>
> Droidix works and is in regular use, but it's under active development and
> has been tested on a narrow set of hardware: one radio, one ETHOS release,
> one droid. Expect rough edges, and expect things to change.
>
> **Try it in the simulator first, then on a bench with your droid's motors
> disconnected.** Satisfy yourself that every button does what you think it
> does before anything can move. Droidix never touches driving or e-stop —
> those stay on sticks and physical switches — but the commands it sends are
> only as safe as the firmware receiving them. Validate them on your robot,
> and treat every command as a request you're allowed to refuse.
>
> No warranty, as the licence says. If it drives your droid into a wall,
> that's on you.

---

## What you need

- **An FrSky transmitter running ETHOS 26.1 or later** — developed on a Tandem
  X20RS (800×480), and the layout scales itself down for smaller screens such
  as the Twin X Lite S.
- **Two free channels** (CH7 and CH8 by default) between the radio and your
  robot.
- **A robot that listens.** Droidix sends commands; the receiving firmware is
  yours to write. [`docs/protocol.md`](docs/protocol.md) is the complete wire
  specification — value tables, timing, telemetry — so you can implement it on
  an ESP32, a Pico, or whatever is in your droid.

- **Chrome or Edge**, to run the configurator — it uses the browser's file
  access to write straight to the radio. Any browser can still design a
  console; only the one-click update needs Chromium.

---

## Getting started

The configurator installs Droidix for you — there's no separate setup step.

1. **Open `tools/configurator.html`** in Chrome or Edge. It's one file: no
   install, no server, works offline.
2. **Lay out a console**, or just keep the starter layout it opens with. Name
   your model in the header — that name becomes the config file on the radio.
3. **Press Update radio.** Choose where it's going:
   - **Radio:** connect it by USB, put it in USB-storage mode, and pick the
     `scripts` folder on the radio's drive.
   - **Simulator:** pick
     `<your sim folder>/<version>/persist/<radio>/scripts`, and quit the
     FrSky Suite app first — while it's running it holds its own copy of that
     folder and writes it back when it closes.

   Droidix lands in a `droidix` folder inside whatever you pick, and the
   choice is remembered. The dialog shows what will change before it writes
   anything, then reads the files back to confirm they landed.
4. **Reboot the radio**, then wire up the two mixes below.

<details>
<summary>Copying the files by hand instead</summary>

Nothing stops you: put the `scripts/droidix` folder into the `scripts` folder
on the radio's drive, so you end up with `/scripts/droidix/main.lua`. For a
simulator there's a helper that finds every simulator radio you have and
copies into each:

```bash
./tools/deploy-sim.sh
```

Quit the FrSky Suite app first, for the reason above.
</details>

---

## Wiring it up on the radio

Droidix doesn't transmit anything by itself. It publishes three **sources**, and
you wire those to channels in the ordinary ETHOS mixer — the same way you'd
wire a stick or a switch. That's the whole integration, and it's deliberate:
if the script crashes or you close it, the mixer has nothing feeding it and the
channels sit at idle. No command can fire from a dead script.

Do this once per model.

**1. Turn the sources on**

**Model → Lua**, and enable `DroidixCmd`, `DroidixArg` and `DroidixAlt`.
Registered Lua sources are off by default on every model, so this step is easy
to miss — if your mixes later show no source to pick, this is why.

**2. Add three mixes**

**Model → Mixer**, then create:

| Mix | Source | Channel | Weight | Notes |
|---|---|---|---|---|
| Command | `DroidixCmd` | CH7 | 100% | which of 15 buttons is pressed |
| Argument | `DroidixArg` | CH8 | 100% | slider value / command payload |
| Bank | `DroidixAlt` | CH16 | 100% | which bank of 15 the command belongs to |

Leave everything else alone: **no trim, no curve, no expo, no offset, no
rate limiting, no slow.** Droidix sends each command as one exact value out of
fifteen, and the closest two are only 50 steps apart — anything that reshapes
or smooths the channel slides a value onto its neighbour, and the robot then
runs the wrong command. If commands aren't landing, a stray curve or trim on
CH7 is the first thing to check.

Channel numbers are yours to change under Console → Settings. CH7, CH8 and
CH16 are simply channels most droid builds have spare.

**3. Open the console**

- **System → Droidix** for the full-screen tool, or
- **Model → Screens → Layout** (full-screen, single zone) **→ Widget →
  Droidix** to keep it as a model screen you can swipe to.

Both are the same console. A widget zone that's too short to fit the grid shows
a compact status tile instead and tells you so.

**4. Check it before wiring a robot**

Open the radio's channel monitor with Droidix on screen and press a button. CH7
should jump to a value, hold briefly, and drop back to the **bottom** of its
range — that's "nothing pressed" in Droidix, not centre. Press a button from a
different page group and CH16 moves too. If CH7 rests anywhere but the bottom,
something else is mixed onto that channel.

Droidix can also show you the raw numbers on the radio itself: turn on
**Console → Settings → Debug overlay** and it prints the live CH7, CH16 and
CH8 values in a corner of the screen, which is the quickest way to compare
what the radio sends against what your robot logs.

---

## The configurator

Beyond installing Droidix, the editor is where you actually design the console.

- **Lay out buttons** on the 10×6 grid by dragging and resizing, with a live
  preview of exactly what the radio will draw.
- **Choose from 207 icons** — 54 drawn glyphs plus 153 emoji — or upload your
  own image for a button.
- **Pick a look**: filled plates, coloured outlines, or the original rounded
  style, with border width and background to match.
- **Keep a library of models.** The model you're editing is named in the
  header; switch between them there. Edits save automatically.
- **Update radio** copies the Droidix program *and* every model you tick,
  straight into the radio's or simulator's `scripts` folder, then reads the
  files back to verify they landed. It tells you what actually changed rather
  than blindly rewriting everything.

![The Droidix configurator](docs/images/configurator.png)

Your work survives a refresh — the session is autosaved locally, images and
all.

### Three pages, laid out how you like

Buttons can be any size on a 10×6 grid, mixed freely with labels, sliders and
image buttons. The pages above and below are one config file:

| Moves | Extras |
|---|---|
| ![Moves page](docs/images/console-moves.png) | ![Extras page](docs/images/console-extras.png) |

Left: directional icons, section labels, and four state buttons shown in their
"off" state — they light up when the droid acknowledges. Right: proportional
sliders, more states, and utility commands.

---

## How it works

Droidix sends a button press as a **pair of values**: which of fifteen
positions is pressed, on the command channel, and which bank of fifteen that
position belongs to, on the bank channel. Three banks give 45 buttons, and you
can place any of them on any page. A third channel carries the argument for
sliders.

Buttons fill bank 1 first, so a console with fifteen or fewer buttons never
switches bank at all. When a press does cross banks, the radio names the new
bank first, waits 50 ms for it to settle, and only then sends the command —
so the robot never sees a command value while the bank is still changing.

- **Momentary** buttons pulse for 150 ms.
- **State** buttons hold their value while you hold the button; a quick tap
  toggles instead, and the robot confirms by acknowledging over telemetry.
  (ETHOS stops reporting a touch once it becomes a long press and never sends
  the release, so a hold ends once the radio has heard nothing from your
  finger for a while — 1.5 s by default, adjustable up to 10 s under
  Console → Settings → Hold timeout. Longer allows longer holds; shorter
  stops a released command sooner. For a state that should stay on
  indefinitely, tap it rather than holding — a tap toggles and never times
  out.)
- **Proportional** sliders map 0–100% onto the ARG channel.
- **Telemetry comes back** over S.Port: a state-acknowledgement mask, 16 error
  flags, and any sensors you want shown in the status bar.

### Reading it on the robot

Your receiver hands you channel values however your setup does it — SBUS from
an FrSky receiver, CRSF, or an ESP32 reading the bus directly. Droidix cares
only that you end up with the raw 11-bit channel numbers, 172 to 1811.

**The idea in one paragraph.** The command channel rests at 172 — the bottom
of its range, *not* the centre — whenever nothing is pressed. A press puts it
on one of fifteen fixed values, and the bank channel says which group of
fifteen you're in: below 900 is bank 1, up to 1200 is bank 2, above that is
bank 3. Button number is `(bank − 1) × 15 + position`. Decoding is a table
lookup plus two comparisons, with no arithmetic to get wrong.

```c
// Decode CH7 (command) and CH16 (bank) into a Droidix button number.
// Both inputs are raw channel values as the receiver delivers them.
#define DRX_RELEASED      172   // nothing pressed
#define DRX_RELEASED_TOL   40   // how far from 172 still counts as released
#define DRX_RUNG_TOL       20   // under half the tightest gap between values

static const uint16_t DRX_LADDER[15] = {
   288,  376,  478,  580,  682,  784,  834,  886,
  1090, 1192, 1294, 1396, 1498, 1600, 1702
};

// Returns 1..45, or 0 for "nothing pressed / not a valid value".
int droidix_decode(uint16_t cmd, uint16_t bank_ch) {
    if (abs((int)cmd - DRX_RELEASED) <= DRX_RELEASED_TOL) return 0;

    // Nearest entry in the table. The gaps are deliberately uneven, so
    // match against the values themselves rather than computing an index.
    int pos = -1, best = DRX_RUNG_TOL + 1;
    for (int i = 0; i < 15; i++) {
        int d = abs((int)cmd - (int)DRX_LADDER[i]);
        if (d < best) { best = d; pos = i; }
    }
    if (pos < 0) return 0;   // between two values: a transition, or noise

    int bank = (bank_ch > 1200) ? 2 : (bank_ch > 900) ? 1 : 0;
    return bank * 15 + pos + 1;
}
```

**Then act on it.** Button numbers are stable identities: button 7 is whatever
the config assigned to slot 7, and the configurator keeps them unique for you
and shows which bank each one lands in. A practical loop looks like:

```c
static int last_button = 0;
int button = droidix_decode(ch7_raw, ch16_raw);

if (button != last_button) {
    if (button != 0) on_command_start(button, ch8_percent);  // pressed
    else             on_command_end(last_button);            // released
    last_button = button;
}
```

Debounce it before you act: require the same value on 5–10 consecutive frames
(roughly 50–100 ms) before treating a press as real, and read the bank once,
at the moment the press confirms. The radio never changes bank mid-press, so a
bank reading that shifts during one is noise.

- **Momentary** commands appear for about 150 ms and vanish — treat the
  *start* as the event and ignore the release.
- **State** commands stay present for as long as the button is held. Time it:
  under ~400 ms is a tap (toggle that state), longer is a hold (stay on until
  it clears). Then set the matching bit in your acknowledgement mask so the
  console can light the button up.
- **Proportional** commands hold their value while the slider moves; read CH8
  each frame for the value.

**Telemetry back.** Send a 16-bit state-acknowledgement mask (bit *n* = the
state assigned feedback bit *n* is on) and a 16-bit error bitfield as S.Port
sensors. The console shows acknowledged states as lit, unacknowledged ones as
"asked for but not confirmed", and announces error bits as they rise.

Sanity checks worth building in: ignore any button your firmware doesn't know,
treat every command as a *request* you're allowed to refuse, and never let a
decoded command drive motion your own safety logic wouldn't allow.

Full details — both value tables, the bank-change timing, failsafe
requirements, the acknowledgement handshake and the migration notes from
earlier protocol versions — are in [`docs/protocol.md`](docs/protocol.md).

---

## Configuring by hand

Each model gets its own file, `scripts/droidix/cfg_<model>.lua`, written in
plain Lua and safe to edit in any text editor. Droidix writes one out on first
run, so there's always an example to copy.

[`docs/configuring.md`](docs/configuring.md) covers the schema in full: the
grid, button kinds, colours and icons, feedback bits, error labels, status
readouts, and every setting on the console's own settings page.

---

## Development

```
scripts/droidix/        the console itself — what runs on the radio
  main.lua              registration, input, state, drawing
  ui/                   theme, components, pages, grid
  config.lua            schema, migration, safe load/save
  pipeline.lua          command queue and hold machine
tools/
  configurator/         the editor's source (built into configurator.html)
  gen-icons.py          draws the icon set and emoji bitmaps
  gen-configurator-data.lua   snapshots theme/defaults for the editor
  deploy-sim.sh         copy the console into a local simulator
tests/                  host-run Lua suites
docs/                   protocol, configuring, research notes
```

Run everything before sending a change:

```bash
for f in tests/test_*.lua; do lua5.4 "$f" || exit 1; done   # radio-side Lua
node tools/configurator/tests/run.mjs                       # configurator
node tools/configurator/build.mjs                           # rebuild the editor
```

`tools/configurator.html` is **generated**. Edit
`tools/configurator/index.html` and `lib/*.mjs`, then rebuild — a drift test
fails the suite if the committed file doesn't match a fresh build.

The Lua suites run on the host with no radio attached: they stub the ETHOS
globals, so a logic mistake fails in a second rather than on a droid.

**A note on the ETHOS API docs.** Development leans on FrSky's own LuaDoc for
the exact signatures. Those pages are FrSky's copyrighted material, so they
aren't redistributed here — fetch your own copy and drop it in
`docs/luadoc-26.1.0-rc6/` (git ignores that path) if you want it offline.

---

## Safety

These are design rules, not preferences:

- **Driving and e-stop stay physical.** Sticks and switches, never a
  touchscreen button, never routed through Lua.
- **Script death is safe by construction.** Droidix publishes source values;
  the mixer drives the channels. No live script, no output.
- **One command at a time.** The pipeline serialises presses so two commands
  can never overlap on the wire.
- **The robot decides what's allowed.** Treat every command as a request and
  validate it receiver-side.

---

## License

MIT — see [LICENSE](LICENSE). Use it, change it, build on it, sell something
made with it; just keep the copyright notice with any copy.

The **Droidix name and emblem** aren't part of that grant. Fork the code
freely, but give your version its own name so nobody mistakes it for this one.

Contributions are welcome under the same terms — run the three commands above
before opening a pull request.
