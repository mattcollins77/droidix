# Droidix

A touchscreen control console for your droid, running on the radio you already
fly it with.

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
  specification — band tables, timing, telemetry — so you can implement it on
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

Droidix doesn't transmit anything by itself. It publishes two **sources**, and
you wire those to channels in the ordinary ETHOS mixer — the same way you'd
wire a stick or a switch. That's the whole integration, and it's deliberate:
if the script crashes or you close it, the mixer has nothing feeding it and the
channels sit at idle. No command can fire from a dead script.

Do this once per model.

**1. Turn the sources on**

**Model → Lua**, and enable both `DroidixCmd` and `DroidixArg`. Registered Lua
sources are off by default on every model, so this step is easy to miss — if
your mixes later show no source to pick, this is why.

**2. Add two mixes**

**Model → Mixer**, then create:

| Mix | Source | Channel | Weight | Notes |
|---|---|---|---|---|
| Command | `DroidixCmd` | CH7 | 100% | which button was pressed |
| Argument | `DroidixArg` | CH8 | 100% | slider value / command payload |

Leave everything else alone: **no trim, no curve, no expo, no offset, no
rate limiting.** Droidix places each command in a narrow value band, and
anything that reshapes the channel moves those bands — the robot then decodes
the wrong command or none at all. If you're not seeing commands land, a stray
curve or trim on CH7 is the first thing to check.

Channel numbers are yours to change (Droidix's own settings page records which
you used, purely as documentation). CH7/CH8 are simply channels most droid
builds have spare.

**3. Open the console**

- **System → Droidix** for the full-screen tool, or
- **Model → Screens → Layout** (full-screen, single zone) **→ Widget →
  Droidix** to keep it as a model screen you can swipe to.

Both are the same console. A widget zone that's too short to fit the grid shows
a compact status tile instead and tells you so.

**4. Check it before wiring a robot**

Open the radio's channel monitor with Droidix on screen and press a button. CH7
should jump to a value, hold briefly, and return to centre. Nothing pressed
should read centre (0%). If CH7 sits off-centre at rest, something else is
mixed onto that channel.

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

Droidix encodes each command as a **value band** on one channel (CMD) with an
argument on a second (ARG). Sixty-four command slots, each a distinct band with
guard gaps either side, and a wide idle zone in the middle that means "nothing
pressed".

- **Momentary** buttons pulse for 150 ms.
- **State** buttons hold their band while you hold the button; a quick tap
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
only that you end up with CH7 and CH8 as percentages from −100 to +100.

**The idea in one paragraph.** The middle of CH7 means "nothing pressed": any
value within ±8% is idle. Outside that, the channel is divided into 64 narrow
bands, 32 below centre and 32 above, each 2.8125% wide. Band centres start at
±11.40625% and step outwards. Slot 1 is the first band below centre, slot 33
the first above. Decoding is: reject the idle zone, work out which band you're
in, and that's the command number.

```c
// Decode CH7 (cmd) and CH8 (arg) into a Droidix command.
// Both inputs are percentages, -100.0 .. +100.0.
#define IDLE_BAND      8.0f      // |cmd| below this = nothing pressed
#define FIRST_BAND     11.40625f // centre of slot 1 / slot 33
#define BAND_SPACING   2.8125f   // distance between adjacent band centres
#define SLOTS_PER_SIDE 32

// Returns 1..64, or 0 for "idle / not a valid command".
int droidix_decode(float cmd_pct) {
    float mag = fabsf(cmd_pct);
    if (mag < IDLE_BAND) return 0;

    // Which band is this magnitude nearest?
    int index = (int)lroundf((mag - FIRST_BAND) / BAND_SPACING);
    if (index < 0 || index >= SLOTS_PER_SIDE) return 0;

    // Reject anything sitting in a guard gap rather than on a band centre --
    // a value mid-transition, or noise, should decode as nothing.
    float expected = FIRST_BAND + index * BAND_SPACING;
    if (fabsf(mag - expected) > BAND_SPACING * 0.4f) return 0;

    return (cmd_pct < 0) ? (index + 1) : (index + 1 + SLOTS_PER_SIDE);
}
```

**Then act on it.** Slots are stable identities: slot 7 is whatever button the
config assigned to slot 7, and the configurator keeps them unique for you. A
practical loop looks like:

```c
static int last_slot = 0;
int slot = droidix_decode(ch7_percent);

if (slot != last_slot) {
    if (slot != 0) on_command_start(slot, ch8_percent);  // pressed
    else           on_command_end(last_slot);            // released
    last_slot = slot;
}
```

- **Momentary** commands appear for about 150 ms and vanish — treat the
  *start* as the event and ignore the release.
- **State** commands stay present for as long as the button is held. Time it:
  under ~400 ms is a tap (toggle that state), longer is a hold (stay on until
  it clears). Then set the matching bit in your acknowledgement mask so the
  console can light the button up.
- **Proportional** commands hold their band while the slider moves; read CH8
  each frame for the value.

**Telemetry back.** Send a 16-bit state-acknowledgement mask (bit *n* = the
state assigned feedback bit *n* is on) and a 16-bit error bitfield as S.Port
sensors. The console shows acknowledged states as lit, unacknowledged ones as
"asked for but not confirmed", and announces error bits as they rise.

Sanity checks worth building in: ignore any slot your firmware doesn't know,
treat every command as a *request* you're allowed to refuse, and never let a
decoded command drive motion your own safety logic wouldn't allow.

Full details — the exact band table for all 64 slots, timing tolerances, the
acknowledgement handshake and worked receiver pseudocode — are in
[`docs/protocol.md`](docs/protocol.md).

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
- **One command at a time.** The pipeline serialises presses so two bands can
  never overlap on the wire.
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
