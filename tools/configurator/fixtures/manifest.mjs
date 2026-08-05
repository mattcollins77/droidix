// GENERATED — run tools/gen-configurator-data.lua
// Do not hand-edit. Shared fixture manifest (spec §5): one canonical
// list (this script's own FIXTURE_MANIFEST table) drives BOTH this JS
// array (tools/configurator/tests/test_model.mjs) and fixtures/
// manifest.lua (tests/test_configurator_fixtures.lua) -- the drift test
// proves they agree by regenerating both from that same source and
// byte-diffing each against its committed file.

export const fixtures = [
  {
    "file": "valid-default.lua",
    "verdict": "valid"
  },
  {
    "file": "valid-custom.lua",
    "verdict": "valid"
  },
  {
    "errorClass": "overlap",
    "file": "invalid-overlap.lua",
    "verdict": "invalid"
  },
  {
    "errorClass": "duplicate-slot",
    "file": "invalid-slot-dupe.lua",
    "verdict": "invalid"
  },
  {
    "errorClass": "color",
    "file": "invalid-color.lua",
    "verdict": "invalid"
  },
  {
    "errorClass": "page",
    "file": "invalid-page.lua",
    "verdict": "invalid"
  },
  {
    "errorClass": "wrap",
    "file": "invalid-wrap.lua",
    "verdict": "invalid"
  },
  {
    "errorClass": "kind-latched",
    "file": "invalid-latched-fresh.lua",
    "verdict": "invalid"
  },
  {
    "errorClass": "feedback-bit-dupe",
    "file": "invalid-feedbackbit-dupe.lua",
    "verdict": "invalid"
  },
  {
    "errorClass": "feedback-bit-range",
    "file": "invalid-feedbackbit-range.lua",
    "verdict": "invalid"
  },
  {
    "errorClass": "mode-field",
    "file": "invalid-old-mode-field.lua",
    "verdict": "invalid"
  },
  {
    "errorClass": "label-field",
    "file": "invalid-label-with-slot.lua",
    "verdict": "invalid"
  },
  {
    "errorClass": "page",
    "file": "invalid-bad-page-key.lua",
    "verdict": "invalid"
  }
];
