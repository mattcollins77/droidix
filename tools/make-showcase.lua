-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Builds the showcase console used for the README screenshots:
--
--   lua5.4 tools/make-showcase.lua [outfile]
--
-- Three pages that between them exercise every element Droidix can draw --
-- hero and standard buttons, 2x1 and 4x1 bars, drawn icons, emoji, an image
-- button, label markers, state buttons with ack bits, and sliders -- laid
-- out on the same 10x6 grid the radio uses. Built through config.lua's own
-- serializer and validated against commands.lua's real M.define(), so the
-- result is a config the radio would accept, not a hand-typed approximation
-- that only looks right in a screenshot.
package.path = "scripts/droidix/?.lua;scripts/droidix/ui/?.lua;" .. package.path

local Config = require "config"
local Commands = require "commands"

-- The user-uploaded image already present in the simulator; referenced by
-- name only (the file itself lives in the target's images/ folder).
local IMAGE = "91769419_65fb_40cf_bb28_994bf3a5f529.png"

local slot = 0
local function next_slot()
  slot = slot + 1
  return slot
end

local cmds = {}
local function add(t)
  if t.kind ~= "label" then t.slot = t.slot or next_slot() end
  cmds[#cmds + 1] = t
end

-- ---- Page 1: sounds -- size range, icons, emoji, an image button --------
add{ id = "lbl1", kind = "label", label = "Soundboard", page = "page1", color = "orange", at = 1, w = 4, h = 1 }
add{ id = "photo", kind = "momentary", label = "Droid", page = "page1", color = "steel", at = 8, w = 3, h = 3, image = IMAGE }
add{ id = "beep", kind = "momentary", label = "Beep", page = "page1", color = "orange", icon = "speaker", at = 11, w = 3, h = 3 }
add{ id = "whistle", kind = "momentary", label = "Whistle", page = "page1", color = "orange", icon = "emoji-notes", at = 14, w = 2, h = 2 }
add{ id = "chirp", kind = "momentary", label = "Chirp", page = "page1", color = "orange", icon = "emoji-bird", at = 16, w = 2, h = 2 }
add{ id = "laugh", kind = "momentary", label = "Laugh", page = "page1", color = "green", icon = "emoji-grin", at = 34, w = 2, h = 2 }
add{ id = "scream", kind = "momentary", label = "Scream", page = "page1", color = "red", icon = "emoji-shock", at = 36, w = 2, h = 2 }
add{ id = "alarm", kind = "momentary", label = "Alarm", page = "page1", color = "red", icon = "siren", at = 38, w = 3, h = 2 }
add{ id = "volume", kind = "proportional", label = "Volume", page = "page1", color = "blue", at = 41, w = 3, h = 1 }
add{ id = "chat1", kind = "momentary", label = "Chat 1", page = "page1", color = "steel", at = 51, w = 2, h = 1 }
add{ id = "chat2", kind = "momentary", label = "Chat 2", page = "page1", color = "steel", at = 53, w = 2, h = 1 }
add{ id = "random", kind = "momentary", label = "Random", page = "page1", color = "blue", icon = "emoji-dice", at = 55, w = 4, h = 1 }
add{ id = "mute", kind = "state", label = "Mute", page = "page1", color = "steel", icon = "mute", at = 59, w = 2, h = 1, feedbackBit = 0 }

-- ---- Page 2: moves -- directional icons and ack-confirmed states --------
add{ id = "lbl2", kind = "label", label = "Dome", page = "page2", color = "blue", at = 1, w = 3, h = 1 }
add{ id = "domel", kind = "momentary", label = "Dome L", page = "page2", color = "blue", icon = "arrow-left", at = 11, w = 2, h = 2 }
add{ id = "domer", kind = "momentary", label = "Dome R", page = "page2", color = "blue", icon = "arrow-right", at = 13, w = 2, h = 2 }
add{ id = "nod", kind = "momentary", label = "Nod", page = "page2", color = "steel", icon = "arrow-down", at = 15, w = 2, h = 2 }
add{ id = "spin", kind = "momentary", label = "Spin", page = "page2", color = "steel", icon = "rotate-cw", at = 17, w = 2, h = 2 }
add{ id = "reset", kind = "momentary", label = "Centre", page = "page2", color = "steel", icon = "target", at = 19, w = 2, h = 2 }
add{ id = "lbl3", kind = "label", label = "Mood", page = "page2", color = "green", at = 31, w = 3, h = 1 }
add{ id = "happy", kind = "state", label = "Happy", page = "page2", color = "green", icon = "face-happy", at = 41, w = 2, h = 2, feedbackBit = 1 }
add{ id = "sassy", kind = "state", label = "Sassy", page = "page2", color = "orange", icon = "face-sad", at = 43, w = 2, h = 2, feedbackBit = 2 }
add{ id = "alert", kind = "state", label = "Alert", page = "page2", color = "red", icon = "face-alert", at = 45, w = 2, h = 2, feedbackBit = 3 }
add{ id = "sleep", kind = "state", label = "Sleep", page = "page2", color = "blue", icon = "face-sleep", at = 47, w = 2, h = 2, feedbackBit = 4 }
add{ id = "wave", kind = "momentary", label = "Wave", page = "page2", color = "steel", icon = "emoji-wave", at = 49, w = 2, h = 2 }

-- ---- Page 3: extras -- sliders, lights, utility ------------------------
add{ id = "lbl4", kind = "label", label = "Levels", page = "page3", color = "orange", at = 1, w = 3, h = 1 }
add{ id = "domespeed", kind = "proportional", label = "Dome Speed", page = "page3", color = "blue", at = 11, w = 5, h = 1 }
add{ id = "tilt", kind = "proportional", label = "Head Tilt", page = "page3", color = "blue", at = 21, w = 5, h = 1 }
add{ id = "bright", kind = "proportional", label = "Lights", page = "page3", color = "orange", at = 31, w = 5, h = 1 }
add{ id = "lights", kind = "state", label = "Lights", page = "page3", color = "orange", icon = "bulb", at = 17, w = 2, h = 2, feedbackBit = 5 }
add{ id = "laser", kind = "state", label = "Laser", page = "page3", color = "red", icon = "emoji-zap", at = 19, w = 2, h = 2, feedbackBit = 6 }
add{ id = "lbl5", kind = "label", label = "System", page = "page3", color = "steel", at = 41, w = 3, h = 1 }
add{ id = "dock", kind = "momentary", label = "Dock", page = "page3", color = "green", icon = "home", at = 47, w = 2, h = 2 }
add{ id = "estop", kind = "momentary", label = "Halt", page = "page3", color = "red", icon = "stop", at = 49, w = 2, h = 2 }
add{ id = "reboot", kind = "momentary", label = "Reboot", page = "page3", color = "steel", icon = "power", at = 51, w = 3, h = 1 }
add{ id = "diag", kind = "momentary", label = "Diagnostics", page = "page3", color = "steel", icon = "gauge", at = 54, w = 3, h = 1 }

-- Validate every entry the way the radio will, so a bad showcase fails here
-- rather than rendering wrong in a screenshot.
for _, c in ipairs(cmds) do
  local ok, err = pcall(Commands.define, c)
  assert(ok, "invalid showcase entry " .. tostring(c.id) .. ": " .. tostring(err))
end

local cfg = Config.defaults()
cfg.commands = cmds
cfg.pageTitles = { page1 = "Sounds", page2 = "Moves", page3 = "Extras" }
cfg.buttonStyle = "chamfer"
cfg.statusItems = {
  { source = "Voltage", label = "BATT", format = "%.1fV", header = true },
  { source = "Temp", label = "TEMP", format = "%.0fC", header = true },
  { source = "Current", label = "AMPS", format = "%.1fA", header = true },
}

local out = arg[1] or "tools/showcase.lua"
local f = assert(io.open(out, "w"))
f:write(Config.serialize(cfg))
f:close()
print(string.format("wrote %s — %d entries, %d slots used", out, #cmds, slot))
