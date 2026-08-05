#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Matt Collins
# Deploys scripts/droidix/ into an ETHOS simulator's persist directory, so
# the simulator loads exactly what's in this repo (not a stale hand-copied
# snapshot).
#
# Usage:
#   ./tools/deploy-sim.sh                       # default/env SIM_PERSIST
#   ./tools/deploy-sim.sh /path/to/persist/X20RS
#   SIM_PERSIST=/path/to/persist/X20RS ./tools/deploy-sim.sh
#
# Precedence: first CLI argument > $SIM_PERSIST env var > auto-discovery.
#
# Auto-discovery: FrSky Suite's "local simulator directory" is set to
# "<repo>/Ethos Simulator" (keeps sim storage out of the TCC-protected app
# bundle). Simulator storage is per-ETHOS-version, per-radio:
#   <sim dir>/<ETHOS version>/persist/<radio>/
# We pick the newest version dir containing persist/X20RS. If none exists
# yet, launch the simulator once with that directory configured so it
# creates its tree.
#
# See README.md "Testing in the simulator" for the full convention and the
# edit -> deploy -> simulator.reloadScripts() iteration loop.

set -euo pipefail

SCRIPT_DIR_EARLY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SIM_ROOT="${SIM_ROOT:-$(cd "$SCRIPT_DIR_EARLY/.." && pwd)/Ethos Simulator}"

# Which radio's persist tree to deploy into. "all" (the default) deploys to
# EVERY radio the simulator has created storage for -- the sim can be
# switched between radios in the Suite UI (X20RS, TWXLITES, ...), and a
# deploy that only ever updated one of them silently left the others running
# whatever was last copied there (2026-08-05: testing moved to a Twin X Lite
# S and the scripts there were days stale).
RADIO="${RADIO:-all}"

discover_persist() {
  # newest <version>/persist/<radio> under SIM_ROOT (version-sort, last wins)
  local pattern="*/persist/${RADIO}"
  if [ "$RADIO" = "all" ]; then pattern="*/persist/*"; fi
  local found=""
  if [ -d "$SIM_ROOT" ]; then
    while IFS= read -r d; do found="$d"; done < <(
      find "$SIM_ROOT" -mindepth 3 -maxdepth 3 -type d -path "$pattern" 2>/dev/null | sort -V
    )
  fi
  printf '%s' "$found"
}

# Every persist tree (newest version dir only), one per line -- the "all"
# default's deploy list.
discover_all_persist() {
  if [ ! -d "$SIM_ROOT" ]; then return; fi
  local newest_version=""
  newest_version="$(find "$SIM_ROOT" -mindepth 2 -maxdepth 2 -type d -name persist 2>/dev/null | sort -V | tail -1)"
  [ -z "$newest_version" ] && return
  find "$newest_version" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort
}

# An explicit path (argument or env var) always wins and deploys to exactly
# that one tree. Otherwise RADIO decides: a named radio deploys to that
# radio's tree, and the "all" default deploys to every radio the simulator
# has storage for -- see RADIO's own comment above.
EXPLICIT_PERSIST="${1:-${SIM_PERSIST:-}}"
if [ -z "$EXPLICIT_PERSIST" ] && [ "$RADIO" = "all" ]; then
  TARGETS="$(discover_all_persist)"
  if [ -z "$TARGETS" ]; then
    echo "error: no simulator persist directory found under: $SIM_ROOT" >&2
    echo "  In FrSky Suite, set the local simulator directory to that path and" >&2
    echo "  launch a simulator once so it creates <version>/persist/<radio>," >&2
    echo "  or pass an explicit path as the first argument / SIM_PERSIST env var." >&2
    exit 1
  fi
  # Re-run this script once per tree with an explicit path, so the whole
  # copy/protect body below stays written for exactly one destination.
  rc=0
  while IFS= read -r tree; do
    [ -z "$tree" ] && continue
    "${BASH_SOURCE[0]}" "$tree" || rc=$?
  done <<< "$TARGETS"
  exit $rc
fi

DEFAULT_SIM_PERSIST="$(discover_persist)"
SIM_PERSIST="${EXPLICIT_PERSIST:-$DEFAULT_SIM_PERSIST}"

if [ -z "$SIM_PERSIST" ]; then
  echo "error: no simulator persist directory found under: $SIM_ROOT" >&2
  echo "  In FrSky Suite, set the local simulator directory to that path and" >&2
  echo "  launch the X20RS simulator once so it creates <version>/persist/X20RS," >&2
  echo "  or pass an explicit path as the first argument / SIM_PERSIST env var." >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SRC="$REPO_ROOT/scripts/droidix"
DEST="$SIM_PERSIST/scripts/droidix"

if [ ! -d "$SRC" ]; then
  echo "error: source directory not found: $SRC" >&2
  exit 1
fi

if [ ! -d "$SIM_PERSIST" ]; then
  echo "error: simulator persist directory not found: $SIM_PERSIST" >&2
  echo "  Launch the target simulator (matching ETHOS version + radio) at" >&2
  echo "  least once so its persist directory exists, or pass the correct" >&2
  echo "  path as the first argument or via the SIM_PERSIST env var." >&2
  echo "  See README.md 'Testing in the simulator' for the per-version," >&2
  echo "  per-radio persist-directory convention." >&2
  exit 1
fi

mkdir -p "$DEST"

# --exclude 'cfg_*.lua' / the stash-and-restore fallback below: each model's
# cfg_<modelkey>.lua lives INSIDE scripts/droidix/ alongside main.lua etc
# (README.md "Per-model buttons"), written per-model at runtime by
# main.lua's own resolveCommands()/config.lua save path (or by the visual
# configurator's own Deploy/Save, tools/configurator/lib/deploy.mjs) --
# never part of THIS repo's scripts/droidix/ tree. Without protecting it,
# --delete (or the no-rsync fallback's wipe-and-recopy) would silently
# erase every model's saved button layout on every plain script redeploy.
# Configs survive script redeploys either way: this script and the
# configurator's own Deploy can each safely own writing a config file, and
# neither one can ever wipe what the other wrote.
if command -v rsync >/dev/null 2>&1; then
  rsync -a --delete --exclude 'cfg_*.lua' --exclude 'images/' "$SRC/" "$DEST/"
else
  # No rsync: emulate --delete (fresh copy, so files removed upstream don't
  # linger) while still protecting cfg_*.lua -- stash any pre-existing ones
  # aside before the wipe, restore them after the fresh copy. (Cheap
  # insurance, not just belt-and-braces: SRC never contains a cfg_*.lua of
  # its own -- see the comment above -- so the restore step can never be
  # shadowed by one freshly copied from SRC, but stashing BEFORE the wipe
  # and restoring AFTER the copy keeps that true even if that ever changed.)
  CFG_STASH="$(mktemp -d)"
  trap 'rm -rf "$CFG_STASH"' EXIT
  find "$DEST" -maxdepth 1 -type f -name 'cfg_*.lua' -exec cp {} "$CFG_STASH/" \;
  # images/ holds user-uploaded button faces written by the configurator's
  # Deploy — like cfg files, they exist ONLY in the target, never in this
  # repo's source tree, so a wipe-and-recopy would destroy them (it did
  # once, 2026-08-05 — hence the rsync path's --exclude 'images/' too).
  if [ -d "$DEST/images" ]; then cp -R "$DEST/images" "$CFG_STASH/images"; fi
  rm -rf "$DEST"
  mkdir -p "$DEST"
  cp -R "$SRC/." "$DEST/"
  find "$CFG_STASH" -maxdepth 1 -type f -name 'cfg_*.lua' -exec cp {} "$DEST/" \;
  if [ -d "$CFG_STASH/images" ]; then cp -R "$CFG_STASH/images" "$DEST/images"; fi
fi

echo "Deployed scripts/droidix/ -> $DEST"
echo "Files:"
find "$DEST" -type f | sed "s|^$DEST/|  |" | sort
