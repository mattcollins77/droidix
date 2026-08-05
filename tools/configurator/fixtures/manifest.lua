-- GENERATED — run tools/gen-configurator-data.lua
-- Do not hand-edit. Lua twin of fixtures/manifest.mjs -- see that
-- file's header comment; both are generated from the same source table.
return {
  [1] = {
    ["file"] = "valid-default.lua",
    ["verdict"] = "valid",
  },
  [10] = {
    ["errorClass"] = "feedback-bit-range",
    ["file"] = "invalid-feedbackbit-range.lua",
    ["verdict"] = "invalid",
  },
  [11] = {
    ["errorClass"] = "mode-field",
    ["file"] = "invalid-old-mode-field.lua",
    ["verdict"] = "invalid",
  },
  [12] = {
    ["errorClass"] = "label-field",
    ["file"] = "invalid-label-with-slot.lua",
    ["verdict"] = "invalid",
  },
  [13] = {
    ["errorClass"] = "page",
    ["file"] = "invalid-bad-page-key.lua",
    ["verdict"] = "invalid",
  },
  [2] = {
    ["file"] = "valid-custom.lua",
    ["verdict"] = "valid",
  },
  [3] = {
    ["errorClass"] = "overlap",
    ["file"] = "invalid-overlap.lua",
    ["verdict"] = "invalid",
  },
  [4] = {
    ["errorClass"] = "duplicate-slot",
    ["file"] = "invalid-slot-dupe.lua",
    ["verdict"] = "invalid",
  },
  [5] = {
    ["errorClass"] = "color",
    ["file"] = "invalid-color.lua",
    ["verdict"] = "invalid",
  },
  [6] = {
    ["errorClass"] = "page",
    ["file"] = "invalid-page.lua",
    ["verdict"] = "invalid",
  },
  [7] = {
    ["errorClass"] = "wrap",
    ["file"] = "invalid-wrap.lua",
    ["verdict"] = "invalid",
  },
  [8] = {
    ["errorClass"] = "kind-latched",
    ["file"] = "invalid-latched-fresh.lua",
    ["verdict"] = "invalid",
  },
  [9] = {
    ["errorClass"] = "feedback-bit-dupe",
    ["file"] = "invalid-feedbackbit-dupe.lua",
    ["verdict"] = "invalid",
  },
}
