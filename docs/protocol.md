# Droidix Wire Protocol v2

**Supersedes v1.** v2 changes, all breaking for firmware written against v1:
CH9/CH10 (MODE A/MODE B) are **removed** — CMD (CH7) + ARG (CH8) are the
whole wire now; the CMD band table **doubles to 64 slots** (32 → 64, tighter
spacing); a new **state** command kind transmits actual press duration
instead of a fixed pulse; and the robot now talks back over three telemetry
sensors (S.Port) — a state-ack mask, an error-flags bitfield, and any number
of named status readouts. See "Migrating firmware from v1" at the end of
this document for the exact diff.

Link: SBUS24 (11-bit values, one frame ≈ 9 ms). Nominal value mapping:
percent p ∈ [−100, +100] → sbus = round(992 + p × 8.195) (≈173…1812, center 992).
Verify actual values against the ETHOS channel monitor + Droidix debug overlay.

## Channels (defaults — configurable in Droidix settings)

| Ch | Name | Semantics |
|----|------|-----------|
| 1–4 | Drive axes | Native mixes; not Droidix's |
| 5 | Drive-enable | Physical switch; robot must gate all motion on it |
| 6 | E-stop | Physical switch; overrides everything |
| 7 | CMD | Pulsed/held command bands (below) |
| 8 | ARG | 0–100% parameter, valid while CMD is in-band |

**CH9/CH10 (MODE A/MODE B) are freed in v2, not repurposed.** v1's two
latched multi-position mode channels are gone — the `DroidixModeA`/
`DroidixModeB` ETHOS sources and their two native mixes no longer exist on
the radio side at all (`main.lua` no longer registers them). If you're
migrating receiver-side mixer/failsafe config from a v1 setup, delete
whatever failsafe/mixer entries you had wired to CH9/CH10 for those two
channels — nothing on the radio publishes to them any more, so a stale
receiver-side mapping just sits idle, but it's dead weight worth removing.
CH9/CH10 are otherwise ordinary, unused ETHOS channels post-migration —
free for anything else your model needs.

## Command kinds

Every command a robot receives arrives as a CMD band (below) held for some
duration, optionally paired with an ARG value. Which of the following three
*wire* behaviors a given band means is entirely up to your firmware's own
per-slot mapping — the protocol doesn't distinguish kind on the wire itself,
only in how long/whether the band asserts and whether ARG is meaningful.
(A fourth Droidix command kind, `label`, is a screen-only visual marker with
**no wire representation at all** — it never occupies a slot, never asserts
a band, and firmware never sees it; it exists purely for radio-side
button-grid layout.)

- **momentary** — unchanged from v1: a fixed ~150 ms band pulse, then idle.
  Robot fires the action once per pulse.
- **state** — **new in v2, replaces v1's latched/mode-channel concept
  entirely.** The radio transmits **actual press duration** on the CMD band:
  TOUCH_START asserts the command's band continuously; TOUCH_END returns CMD
  to idle. ARG is not meaningful during a state assertion (the radio always
  publishes ARG=0 for the whole hold). The robot is the one deciding what a
  given assertion *means*, using its own tap/hold classification — see
  "State-kind semantics" below. There is no separate mode channel any more:
  a state command's current on/off (or otherwise ack-able condition) is
  reported back over telemetry (S.Port Telemetry Suite, below), not held on
  a second SBUS channel.
- **proportional** — unchanged from v1: a ~150 ms band pulse (same as
  momentary) with ARG sampled at accept-time carrying the 0–100% parameter.

### State-kind semantics (press-duration commands)

A state-kind band's assertion duration is itself the data — the robot
**must** measure how long the band stays continuously asserted between the
edge that confirms it (see "Decoder requirements" below) and the edge that
returns CMD to idle, and classify that single continuous assertion using its
own tap/hold threshold:

- **Assertion shorter than the threshold** ("a tap") — **toggle** the
  command's current state (flip on/off) the moment the band returns to
  idle, then publish the new value on the state-ack mask sensor (below).
- **Assertion ≥ the threshold** ("a hold") — treat the command as **held
  active for exactly as long as the band stays asserted**, then release
  the instant CMD returns to idle. What "held active" means behaviorally
  (e.g. a motor spins only while held, a light stays lit only while held)
  is entirely your firmware's own design — the protocol only pins down the
  wire-level *duration* semantics, not the action.

**Recommended threshold: 400 ms.** This is a firmware-owned, firmware-tuned
value — it doesn't need to match anything the radio does — but Droidix's
own radio-side code mirrors it for a purely cosmetic reason: the touchscreen
UI has to guess, *before any ack arrives*, whether a just-released press
should optimistically show as toggled (the "unconfirmed" seat-line style —
see "State render" below), and it uses the exact same 400 ms cutoff so that
optimistic guess tends to agree with what the robot will actually decide.
That radio-side constant is `HOLD_CLASSIFY_MS = 400` in
`scripts/droidix/main.lua`, documented there as "mirrors the robot's OWN
documented tap/hold threshold ... purely so the radio's optimistic guess
tends to agree" — it never gates the wire itself (TOUCH_START/TOUCH_END
always assert/deassert the band immediately regardless of press duration),
only when the screen flips its own local, unconfirmed display. **If you
tune your firmware's threshold away from 400 ms, update
`HOLD_CLASSIFY_MS` to match** — a mismatch is purely cosmetic (a
feedbackBit-carrying command's display self-corrects the instant the ack
mask confirms the real state; a command with no feedbackBit has no
correction signal and will occasionally show the "wrong" optimistic guess
for one press) — but keeping the two in sync is the whole point of it being
a named, documented constant.

**Only one state-kind hold can assert at a time, by radio-side
construction** — the touchscreen accepts exactly one live TOUCH at a time
(no multi-touch), so a second state button can't physically be pressed
while the first is still held. A momentary/proportional press that arrives
*during* a state hold queues and fires immediately after the hold releases
(see "Pulse/hold arbitration" below); firmware never needs to defend against
two simultaneously-asserted CMD values because there's only ever one CMD
channel.

### State render (radio-side, for context — not itself part of the wire)

The touchscreen shows a state command as engaged with a seat-line accent.
When a `feedbackBit` is configured for that command **and** its ack-mask
source resolves, the seat line reflects the mask's own bit value
(**confirmed** style). Otherwise — no `feedbackBit`, or the mask source
isn't configured/resolving — the seat line is a purely local, optimistic
guess from the tap-classification above, rendered in a dimmer/shorter
**unconfirmed** variant until (if ever) a mask confirms it. This local
guess only ever updates on a tap-classified release; a hold-classified
release never touches it (the radio has no way to guess what "held active"
should display without an ack).

## Pulse/hold arbitration (radio-side command pipeline)

Firmware authors don't need to implement anything from this section — it's
what the radio's own command queue guarantees about the CMD/ARG stream you
will actually see — but it explains patterns you might otherwise mistake for
a bug:

- A **momentary/proportional pulse already in flight** (asserted or in its
  post-assert idle gap, below) always **completes normally** before a new
  state hold takes over — a hold requested while a pulse is running waits
  ("pending") and asserts the *instant* the pipeline reaches idle, ahead of
  anything else queued.
- A **momentary/proportional press that arrives while a state hold is
  asserted** queues and fires only *after* that hold releases (TOUCH_END) —
  it never interrupts or truncates a live hold.
- **Holds never queue behind each other** — practically unreachable given
  the touchscreen's single-touch input model (see above), but if a second
  hold is ever requested while one is already asserting or pending, the
  radio rejects it outright (distinct "reject" haptic on the radio; no wire
  effect at all — the first hold's assertion is completely unaffected).
- Closing the tool, deleting a full-screen widget, or a settings-overlay
  teardown all force CMD/ARG to idle (0/0) immediately, including mid-hold —
  a killed script can never leave a state band stuck asserted.

## CMD band table

Idle = 0% (sbus 992). Idle band: ±8% (±66 sbus), **unchanged from v1**.
**64 slots** (v1 had 32): slot 1–32 negative side, 33–64 positive side.

```
SLOTS_PER_SIDE = 32, MAX_SLOTS = 64
BAND_SPACING_PERCENT = 90 / 32 = 2.8125   (~23 SBUS steps between adjacent bands)
FIRST_BAND_PERCENT   = 10 + BAND_SPACING_PERCENT / 2 = 11.40625

bandPercent(slot ≤ 32) = −(FIRST_BAND_PERCENT + (slot−1)  × BAND_SPACING_PERCENT)
bandPercent(slot ≥ 33) =  (FIRST_BAND_PERCENT + (slot−33) × BAND_SPACING_PERCENT)
```

Bands are twice as dense as v1 (2.8125% spacing vs. v1's 5.625%) but SBUS is
digital/exact — the robot's existing hysteresis + N-stable-frames debounce
(below) stand unchanged against the tighter spacing; only the absolute
number of SBUS steps between adjacent band centers shrinks (~23, from v1's
~46).

Generated with:

```
lua -e 'package.path="scripts/droidix/?.lua;"..package.path; local C=require"commands";
        for s=1,C.MAX_SLOTS do local p=C.bandPercent(s); print(string.format("| %d | %.4f%% | %d |", s, p, C.sbusValue(p))) end'
```

Run 2026-08-05 against this worktree's `scripts/droidix/commands.lua`
(`M.MAX_SLOTS=64`, `M.SLOTS_PER_SIDE=32`, `M.FIRST_BAND_PERCENT=11.40625`,
`M.BAND_SPACING_PERCENT=2.8125`) — output pasted verbatim, unedited:

| Slot | Percent | SBUS |
|------|---------|------|
| 1 | -11.4062% | 899 |
| 2 | -14.2188% | 875 |
| 3 | -17.0312% | 852 |
| 4 | -19.8438% | 829 |
| 5 | -22.6562% | 806 |
| 6 | -25.4688% | 783 |
| 7 | -28.2812% | 760 |
| 8 | -31.0938% | 737 |
| 9 | -33.9062% | 714 |
| 10 | -36.7188% | 691 |
| 11 | -39.5312% | 668 |
| 12 | -42.3438% | 645 |
| 13 | -45.1562% | 622 |
| 14 | -47.9688% | 599 |
| 15 | -50.7812% | 576 |
| 16 | -53.5938% | 553 |
| 17 | -56.4062% | 530 |
| 18 | -59.2188% | 507 |
| 19 | -62.0312% | 484 |
| 20 | -64.8438% | 461 |
| 21 | -67.6562% | 438 |
| 22 | -70.4688% | 415 |
| 23 | -73.2812% | 391 |
| 24 | -76.0938% | 368 |
| 25 | -78.9062% | 345 |
| 26 | -81.7188% | 322 |
| 27 | -84.5312% | 299 |
| 28 | -87.3438% | 276 |
| 29 | -90.1562% | 253 |
| 30 | -92.9688% | 230 |
| 31 | -95.7812% | 207 |
| 32 | -98.5938% | 184 |
| 33 | 11.4062% | 1085 |
| 34 | 14.2188% | 1109 |
| 35 | 17.0312% | 1132 |
| 36 | 19.8438% | 1155 |
| 37 | 22.6562% | 1178 |
| 38 | 25.4688% | 1201 |
| 39 | 28.2812% | 1224 |
| 40 | 31.0938% | 1247 |
| 41 | 33.9062% | 1270 |
| 42 | 36.7188% | 1293 |
| 43 | 39.5312% | 1316 |
| 44 | 42.3438% | 1339 |
| 45 | 45.1562% | 1362 |
| 46 | 47.9688% | 1385 |
| 47 | 50.7812% | 1408 |
| 48 | 53.5938% | 1431 |
| 49 | 56.4062% | 1454 |
| 50 | 59.2188% | 1477 |
| 51 | 62.0312% | 1500 |
| 52 | 64.8438% | 1523 |
| 53 | 67.6562% | 1546 |
| 54 | 70.4688% | 1569 |
| 55 | 73.2812% | 1593 |
| 56 | 76.0938% | 1616 |
| 57 | 78.9062% | 1639 |
| 58 | 81.7188% | 1662 |
| 59 | 84.5312% | 1685 |
| 60 | 87.3438% | 1708 |
| 61 | 90.1562% | 1731 |
| 62 | 92.9688% | 1754 |
| 63 | 95.7812% | 1777 |
| 64 | 98.5938% | 1800 |

## Timing

- Momentary/proportional pulse: band asserted ~150 ms (`Pipeline.PULSE_MS`),
  then idle.
- Inter-command gap: ≥100 ms at idle between pulses (`Pipeline.IDLE_GAP_MS`).
  Pulses never overlap.
- State hold: band asserted for the **actual press duration** (no fixed
  length) — anywhere from a single frame up to as long as a finger stays on
  the screen. No inter-command gap applies to a hold's own release (the
  pipeline resumes whatever's queued on the very same tick CMD returns to
  idle) — the ≥100 ms gap above is specifically the courtesy idle window
  between two *pulses*, not a rule that applies to a hold at all.

## Decoder requirements (robot firmware MUST)

1. Ignore CMD/ARG entirely while SBUS failsafe or frame-lost flags are set.
2. Configure receiver failsafe: CMD/ARG → idle values.
3. Decode by nearest band center with hysteresis of ±⅓ band spacing (v2:
   ±⅓ of 2.8125% ≈ ±0.9375%, ≈ ±8 SBUS steps — tighter in absolute terms
   than v1's ±⅓ of 5.625%, but the same *relative* rule; re-derive from
   whatever `BAND_SPACING_PERCENT` you're actually decoding against rather
   than hardcoding either version's SBUS-step number).
4. Accept a command only after 5–10 consecutive frames (≈50–100 ms) inside
   one band (edge onset: IDLE → CANDIDATE(band, count) → CONFIRMED). This
   applies identically to every kind, including state — the *onset* of a
   state assertion is debounced exactly like a momentary one; what happens
   for the rest of that assertion's lifetime differs by kind (below).
5. **Momentary/proportional**: CONFIRMED → EXECUTE once → wait for CMD to
   return to idle before accepting the next command. Held values never
   re-fire — this is unchanged from v1 and still applies verbatim.
6. **State** (v2, new): CONFIRMED → do **not** fire an action immediately.
   Instead, track the continuous assertion's total duration from CONFIRMED
   until CMD returns to idle:
   - If that duration is **shorter** than your tap/hold threshold
     (recommended 400 ms — see "State-kind semantics" above): on the idle
     transition, **toggle** the command's own state once, and publish the
     new value on the state-ack mask sensor if this command has a
     configured feedback bit.
   - If that duration reaches/exceeds the threshold: treat the command as
     **actively held** for as long as the band stays asserted (whatever
     "held" means for that specific command — a motor running, a light
     lit, etc.), and release it the instant CMD returns to idle. Do **not**
     also toggle the persistent on/off state on release in this branch —
     tap and hold are two distinct, mutually exclusive outcomes of the
     same assertion, decided once, at release, by duration alone.
   - **A band asserted long is one hold, never a repeat-fire.** The same
     "held values never re-fire" principle from rule 5 applies here too —
     do not re-execute the toggle (or re-trigger the hold action) on every
     debounce window while the band merely stays continuously asserted;
     classify the assertion exactly once, at the edge back to idle (or, for
     a live "held" action, drive it continuously for the duration of the
     hold and stop on release — but that's one continuous action, not N
     discrete re-fires).
   - The idle-gap rule (≥100 ms between pulses, above) does **not** apply
     to a hold's own release — a new command (state or otherwise) can begin
     the instant a hold's band returns to idle.
7. Sample ARG at the moment a proportional command is CONFIRMED. ARG is
   meaningless for state/momentary and always reads 0 during a state hold —
   don't sample or act on it for those kinds.
8. Publish the S.Port telemetry suite (below): update the state-ack mask on
   every toggle or hold-start/hold-end for any command with a configured
   feedback bit; keep the error-flags sensor's value equal to your current
   internal error bitmask at all times (the radio does its own rising-edge
   detection on this value — firmware doesn't need to debounce or
   edge-detect it, just keep it current).

## S.Port telemetry suite (robot → radio)

Robot firmware emulates S.Port sensors on the receiver's S.Port pad; ETHOS
discovers them like any other telemetry sensor, and Droidix's Settings
overlay lets the user pick which discovered sensor feeds which role **by
name** — nothing in `scripts/droidix/**` ever hardcodes an appId or a
sensor name; `system.getSource(pickedName)` is the entire radio-side
contract. This section is firmware/robot-side guidance for what to publish
and how to name/number it so it shows up usefully.

**A note on sourcing this section:** the vendored ETHOS 26.1.0-RC6 LuaDoc
(`docs/luadoc-26.1.0-rc6/namespacesport.html`) documents exactly one
function, `sport.getSensor()` (receiver-side sensor *reading*, not used by
Droidix's own Lua at all — Droidix reads telemetry via the generic
`system.getSource()`/`Source:value()` API like every other sensor, the same
mechanism it already uses for battery/RSSI) — it does **not** document
sensor *creation*/appId assignment, because that's a receiver-firmware
concern outside ETHOS Lua's own API surface entirely. The appId guidance
below is therefore **not** LuaDoc-verified; it's the general, widely-used
FrSky S.Port sensor-ID convention (the appId block historically documented
as reserved for user-defined/Lua-custom sensors across the OpenTX/EdgeTX/
FrSky DIY-telemetry ecosystem, the same convention ArduPilot/INAV-style
S.Port passthrough implementations draw custom appIds from) rather than
something pulled from an ETHOS-specific source. **VERIFY** the exact appId
your chosen S.Port library/stack actually assigns before shipping firmware
— treat the two concrete values below as Droidix's own recommended
convention, not a number ETHOS or FrSky enforces.

### State ack mask

- **Purpose**: bit N (0–15) reports the current on/off of whichever
  state-kind command has `feedbackBit = N` configured in Droidix's own
  config (`cfg.commands[i].feedbackBit`, unique across the file). A
  command with no configured `feedbackBit` has no representation in this
  mask at all — it always renders "unconfirmed"/optimistic on the radio,
  by design (see "State render" above).
- **Recommended appId**: `0x5000` — Droidix's own convention (see the
  sourcing note above), inside the S.Port ecosystem's general
  user-defined/custom-sensor appId block (`0x5000`–`0x50FF`). Not
  FrSky-assigned; pick your own value in that block if you prefer, since
  the radio never hardcodes it — only the **sensor name** it resolves to
  matters, picked once in Droidix's Settings → "State feedback source".
- **Value format**: a plain unsigned 16-bit integer (0–65535), bit 0 =
  LSB = `feedbackBit = 0`. Publish the WHOLE mask (not a delta/diff) —
  `main.lua` reads it with `math.floor(value) & 0xFFFF` every tick and
  extracts each configured command's own bit independently, so a stale or
  momentarily-missing sensor reading is always safe to just re-read next
  tick.
- **Update cadence**: update-on-change is sufficient and recommended —
  publish a new mask value whenever ANY tracked bit flips (a toggle
  completing, or a tracked command's hold starting/ending, if that
  command's "held" state is itself meant to be ack-visible). The radio
  polls `:value()` every `wakeup()` tick regardless of whether the
  underlying S.Port frame actually changed, so there's no need to
  re-publish an unchanged mask on a timer — but doing so is harmless.
  Once a mask value is available at all, it's treated as **authoritative**
  for every command with a matching `feedbackBit` — it always overwrites
  the radio's own local optimistic guess, whether or not they agree.

### Error flags

- **Purpose**: a firmware-defined 16-bit bitfield — bit meanings are
  entirely yours to assign; the radio never assumes anything about what a
  given bit means beyond "set = active." Droidix's own config
  (`cfg.errorLabels`, a sparse map `bit → display string`) is how a human
  operator maps your bits to readable text on the radio side — a bit with
  no configured label still announces/badges, just under a generic
  `"Error <N>"` fallback (`main.lua`'s `computeErrorBitLabels`).
- **Recommended appId**: `0x5001` — same convention/caveats as the state
  ack mask above; pick your own, the radio resolves it by name.
- **Value format**: unsigned 16-bit integer, same bit-0-is-LSB convention
  as the ack mask. Keep this sensor's value equal to your CURRENT internal
  error bitmask **at all times** — the radio does its own rising-edge
  detection per bit (comparing this tick's mask against last tick's), so
  firmware does not need to debounce, edge-detect, or "pulse" an error bit
  itself; simply set/clear bits as conditions become true/false and let the
  radio notice the transitions.
- **Radio behavior**: while any bit is set, the status strip shows a small
  alert badge next to the signal bars; a bit's rising 0→1 edge fires an
  announce-bus event (`"robotError"`, TTS + haptic) carrying that bit's
  resolved label; every currently-active bit's label is listed in Settings
  (rebuilt fresh each time the overlay opens) and in the debug overlay.
  Clearing a bit (falling 1→0 edge) is silent by design — only the rising
  edge announces, so a resolved fault doesn't also interrupt the pilot.

### Status readouts (arbitrary named sensors)

- **Purpose**: `cfg.statusItems` (a config list, order = display order) lets
  an operator wire up **any** telemetry sensor your robot publishes —
  standard OR custom — as a small labeled readout, independent of the
  ack-mask/error-flags mechanisms above. Each entry: `{ source, label,
  format, header }` — `source` names the sensor (same
  `system.getSource(name)` mechanism as every other picker in this file),
  `label` is a short (≤6 char recommended) eyebrow shown uppercased,
  `format` is an optional Lua `string.format` pattern applied to the raw
  value (default `"%g"`, cached and only re-rendered when the raw value
  actually changes), and `header = true` promotes an entry into one of the
  status strip's own compact cells (the first 3 `header=true` entries fit;
  the rest are still tracked/available, just not drawn in the strip — see
  README "Status readouts").
- **Naming convention**: for anything with an existing FrSky **standard**
  sensor ID — battery voltage (`VFAS`/`Cels`/etc.), current, RPM, GPS,
  temperature — **use the standard appId**, not a custom one. ETHOS already
  knows the standard IDs and will surface them with their well-known name
  and units automatically, no custom naming/discovery step needed, and
  Droidix's existing battery/RSSI source pickers already consume standard
  sensors this exact way (no new radio-side code path — this is explicitly
  out of scope per the design spec, §6). Reach for a custom appId (same
  `0x5000`–`0x50FF` block as above) only for something that genuinely has
  no standard FrSky sensor type — e.g. a robot-specific counter, a named
  subsystem state, an arbitrary diagnostic value.
- **Sensor discovery**: a custom-appId sensor shows up in ETHOS's telemetry
  sensor list unnamed/raw until an operator renames it (standard ETHOS
  discovery workflow, the same one Droidix's existing battery/RSSI/switch
  source pickers already rely on for every OTHER sensor — see README
  "Settings"); there is no Droidix-specific discovery step beyond that.
  Give each custom sensor you publish a stable, distinguishable raw
  identity (a fixed appId + a physId that doesn't collide with any other
  physical S.Port device on the same bus — ordinary FrSky S.Port
  bus-arbitration, not a Droidix concern) so an operator's rename sticks
  across reboots/re-pairings.
- **Missing sensor**: if a configured `source` name never resolves (not yet
  discovered, wrong name, robot offline), the radio shows a dimmed `"--"`
  for that cell rather than erroring or falling back the whole config —
  same "missing telemetry reads as the emptiest state" convention every
  other status field in this codebase already follows.

## Migrating firmware from v1

If your firmware currently implements the v1 protocol (32 slots, CH7–CH10,
no state-ack/error/status telemetry), the concrete deltas are:

1. **Repartition your CMD band table** to the v2 geometry above (64 slots,
   2.8125% spacing, 11.40625% first-band offset) — every v1 slot's SBUS
   value has moved; do not attempt to keep old slot numbers pointing at
   their old SBUS values.
2. **Drop CH9/CH10 (MODE A/MODE B) decoding entirely** — nothing publishes
   to them any more. Remove any receiver-side failsafe/mixer wiring you had
   for them.
3. **Add hold handling** for whichever slots your firmware wants to treat
   as state-kind (see "Decoder requirements" §6) — track continuous
   assertion duration instead of firing once on CONFIRMED.
4. **Emit the state ack mask and error-flags S.Port sensors** (above) if you
   want Droidix's ack-driven/confirmed rendering and error announcements —
   both are optional; a robot that never publishes either sensor still
   works, state buttons simply render permanently "unconfirmed"-style and
   no error badge/announce ever fires.
5. **Optionally publish additional named status sensors** (standard or
   custom appId) for anything an operator might want wired into
   `cfg.statusItems` on the radio side.
