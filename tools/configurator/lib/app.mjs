// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: DOM wiring (Task 2/3,
// 2026-08-04-droidix-configurator; protocol v2 parity, Task 3,
// 2026-08-04-droidix-protocol-v2; session autosave,
// 2026-08-05-droidix-session-persist; trustworthy deploy,
// 2026-08-05-droidix-deploy-trust). Deliberately thin -- every actual
// decision (hit-testing, drag/resize math, add/delete/slot/feedbackBit
// logic) lives in lib/editor.mjs (pure, node-tested); every actual pixel
// comes from lib/render.mjs; every actual file-I/O/deploy/zip/image decision
// lives in lib/fileio.mjs / lib/deploy.mjs / lib/zip.mjs / lib/images.mjs
// (pure where possible, thin browser-API adapters otherwise -- see those
// files' own header comments); every actual session-autosave DECISION
// (what to persist, how to read it back, "changed since last Save/Deploy",
// relative-time phrasing) lives in lib/session.mjs (pure, node-tested);
// every actual deploy-confirmation DECISION (folder normalization, file
// plan text, existing-cfg mismatch) lives in lib/deployplan.mjs (pure,
// node-tested) -- this file's own session/deploy-related code is just the
// localStorage/IndexedDB (via lib/idb.mjs)/File System Access glue calling
// them, same split. This file's job is exactly: read DOM events -> call a
// lib/*.mjs function -> mutate `state` -> re-validate -> re-draw. This app
// boots from an autosaved session if one exists (see
// restoreSessionFromStorage()/the Boot section below), else from
// model.mjs's newDefault(), same seed the real Droidix radio-side
// resolveCommands() falls back to for an empty commands table.
import { newDefault, validate, migrate, KIND, validateStatusItem } from "./model.mjs";
import { parse, serialize } from "./codec.mjs";
import { colorNames, iconNames, pageMeta, faces } from "../data/generated.mjs";
import { emojiChars } from "../data/emoji.mjs";
import * as library from "./library.mjs";
import { cellRect } from "./geometry.mjs";
import * as render from "./render.mjs";
import * as fileio from "./fileio.mjs";
import * as deploy from "./deploy.mjs";
import * as zip from "./zip.mjs";
import * as imagesLib from "./images.mjs";
import * as session from "./session.mjs";
import * as idb from "./idb.mjs";
import * as deployplan from "./deployplan.mjs";
import {
  hitTest,
  cellAt,
  dragMoveAt,
  resizePlacement,
  withPlacement,
  isValidPlacement,
  createButton,
  deleteCommand,
  applyKindChange,
  buildSlotAssignments,
  buildFeedbackBitAssignments,
  addButtonPlacement,
  HANDLES,
  exportGateState,
  effectivePageTitle,
  parseSettingsNumber,
  MAX_SLOTS,
  FEEDBACK_BIT_MAX,
  BANKS,
  SLOTS_PER_BANK,
  bankFor,
  slotInBank,
  wireValuesFor,
} from "./editor.mjs";

// The 3 canvas/grid-editable pages, canonical order (excludes "settings",
// which is never a canvas page -- see model.mjs's own CANONICAL_PAGE_ORDER
// comment). Reused for the page <select>, the pages-list panel, and the
// header page-name click-to-cycle hotspot.
const CANVAS_PAGES = pageMeta.filter((p) => p.key !== "settings");

const HANDLE_CURSOR = {
  nw: "nwse-resize", se: "nwse-resize",
  ne: "nesw-resize", sw: "nesw-resize",
  n: "ns-resize", s: "ns-resize",
  e: "ew-resize", w: "ew-resize",
};

const state = {
  cfg: newDefault(),
  trivia: undefined, // codec.mjs parse() trivia (leading header comment, if any) -- carried through Save/Deploy/Download so a round-tripped file's header survives
  filename: null,
  model: fileio.DEFAULT_MODEL, // editable "model name" field -- drives Save's download filename and the deploy/bundle cfg entry's own name (fileio.mjs's cfgFilename)
  fileHandle: null, // FileSystemFileHandle from a real Open (showOpenFilePicker) -- present only on the FS Access path; Save writes in place when set, else downloads
  dirty: false,
  page: CANVAS_PAGES[0].key,
  selectedId: null,
  engaged: new Set(), // ephemeral state-kind preview toggle, never saved
  drag: null, // {kind:'move'|'resize', id, handle, startX, startY, orig:{at,w,h}, candidate, valid}
  // Addendum 3 (custom image buttons): in-memory store, filename ->
  // {bytes: Uint8Array, img: HTMLImageElement}. `img` is the decoded
  // element the preview draws (render.mjs's opts.image); `bytes` is what
  // Deploy/Download bundle ship under images/ (deploy.mjs's own `images`
  // param -- see confirmDeploy()/downloadBundle() below). Ephemeral: NOT
  // persisted by Save (which only ever writes the .lua cfg text) -- cleared
  // on Open, same as `engaged`/`selectedId` (a freshly opened file's own
  // image references, if any, simply aren't in the store yet -- see
  // refreshImageWarning()'s own comment).
  images: new Map(),
  // session.mjs's fingerprint(cfg, model) as of the last Save/Deploy/
  // Download bundle (or, on a fresh-defaults boot with nothing to lose, as
  // of boot itself -- see restoreSessionFromStorage()'s own boot-time
  // comment). The beforeunload guard (see near the bottom of this file)
  // compares this against the LIVE fingerprint on every unload attempt --
  // equal means "nothing at risk beyond what's already autosaved to
  // localStorage/IndexedDB", so the guard stays silent; different means the
  // in-memory session has moved on from the last real (file/deploy) output.
  // A restored-but-not-yet-saved session deliberately leaves this `null`
  // (never equal to any real fingerprint string) -- the guard stays active
  // right after a restore, nudging the user toward an actual Save/Deploy
  // rather than letting the browser's own local storage quietly become the
  // only copy of their work indefinitely.
  syncedFingerprint: null,
};

// Deploy has no writable-directory fallback (unlike Open/Save, which always
// degrade to a file input/download) -- computed once at boot, used both to
// gate the Deploy button (applyExportGate) and to show the browser-support
// note below.
const deploySupported = deploy.isFSAccessSupported();

// ---------------------------------------------------------------------
// DOM lookups
// ---------------------------------------------------------------------
const $ = (id) => document.getElementById(id);
const canvas = $("canvas");
const ctx = setupCanvas(canvas);

const el = {
  fileName: $("file-name"),
  dirtyDot: $("dirty-dot"),
  statusbar: $("statusbar"),
  propEmpty: $("prop-empty"),
  propFields: $("prop-fields"),
  label: $("prop-label"),
  kind: $("prop-kind"),
  colorLabel: $("prop-color-label"),
  color: $("prop-color"),
  iconWrap: $("prop-icon-wrap"),
  icon: $("prop-icon"),
  slotWrap: $("prop-slot-wrap"),
  slotLabel: $("prop-slot-label"),
  slot: $("prop-slot"),
  feedbackbitWrap: $("prop-feedbackbit-wrap"),
  feedbackbit: $("prop-feedbackbit"),
  imageWrap: $("prop-image-wrap"),
  imageSize: $("prop-image-size"),
  imageMode: $("prop-image-mode"),
  imageFile: $("prop-image-file"),
  imageUpload: $("prop-image-upload"),
  imageClear: $("prop-image-clear"),
  imageName: $("prop-image-name"),
  engagedWrap: $("prop-engaged-wrap"),
  engaged: $("prop-engaged"),
  page: $("prop-page"),
  del: $("prop-delete"),
  slotBanks: $("slot-banks"),
  slotWire: $("prop-slot-wire"),
  feedbackbitGrid: $("feedbackbit-grid"),
  pagesList: $("pages-list"),
  statusItemsList: $("status-items-list"),
  statusItemsAdd: $("status-items-add"),
  errorLabelsList: $("error-labels-list"),
  btnOpen: $("btn-open"),
  btnSave: $("btn-save"),
  btnDeploy: $("btn-deploy"),
  btnDeployTarget: $("btn-deploy-target"),
  btnDownload: $("btn-download"),
  modelName: $("model-name"),
  ioStatus: $("io-status"),
  fileInput: $("file-input"),
  dirInput: $("dir-input"),
  browserNote: $("browser-note"),
  sessionBanner: $("session-banner"),
  sessionBannerText: $("session-banner-text"),
  sessionDiscard: $("session-discard"),
  deployModalOverlay: $("deploy-modal-overlay"),
  deployModalTarget: $("deploy-modal-target"),
  deployModalNote: $("deploy-modal-note"),
  deployModalPlan: $("deploy-modal-plan"),
  deployFileList: $("deploy-file-list"),
  deployModalExistingLabel: $("deploy-modal-existing-label"),
  deployModalExisting: $("deploy-modal-existing"),
  deployModalSource: $("deploy-modal-source"),
  modelsList: $("models-list"),
  btnModelClear: $("btn-model-clear"),
  modelMenu: $("model-menu"),
  modelMenuList: $("model-menu-list"),
  modelCurrent: $("model-current"),
  btnModelRename: $("btn-model-rename"),
  pageTabs: $("page-tabs"),
  inspectorTabs: $("inspector-tabs"),
  btnModelNew: $("btn-model-new"),
  holdTimeout: $("set-hold-timeout"),
  deployScripts: $("deploy-scripts"),
  deployScriptsLabel: $("deploy-scripts-label"),
  deployModels: $("deploy-models"),
  deployModelsLabel: $("deploy-models-label"),
  deployModalChange: $("deploy-modal-change"),
  deployModalCancel: $("deploy-modal-cancel"),
  deployModalConfirm: $("deploy-modal-confirm"),
};

function setupCanvas(canvasEl) {
  const dpr = window.devicePixelRatio || 1;
  canvasEl.width = Math.round(render.W * dpr);
  canvasEl.height = Math.round(render.H * dpr);
  // Intrinsic size in CSS px; the stylesheet is free to shrink it
  // (max-width:100%) on a narrow window -- pointerPos() converts back.
  canvasEl.style.width = render.W + "px";
  canvasEl.style.height = render.H + "px";
  const c = canvasEl.getContext("2d");
  c.setTransform(dpr, 0, 0, dpr, 0, 0);
  return c;
}

// ---------------------------------------------------------------------
// Static <select> option lists
// ---------------------------------------------------------------------
// The icon picker carries two families (2026-08-05): drawn mask icons and
// emoji. Emoji options show the CHARACTER itself, so the list is browsable
// at a glance instead of being 150 slugs; both go in labelled groups so a
// long list stays navigable.
function fillIconOptions(select, names) {
  select.innerHTML = "";
  const none = document.createElement("option");
  none.value = "";
  none.textContent = "(none)";
  select.appendChild(none);

  const plain = names.filter((n) => !n.startsWith("emoji-"));
  const emoji = names.filter((n) => n.startsWith("emoji-"));

  const gIcons = document.createElement("optgroup");
  gIcons.label = `Icons (${plain.length})`;
  for (const n of plain) {
    const o = document.createElement("option");
    o.value = n;
    o.textContent = n;
    gIcons.appendChild(o);
  }
  select.appendChild(gIcons);

  const gEmoji = document.createElement("optgroup");
  gEmoji.label = `Emoji (${emoji.length})`;
  for (const n of emoji) {
    const slug = n.slice(6);
    const o = document.createElement("option");
    o.value = n;
    o.textContent = `${emojiChars[slug] || ""}  ${slug}`;
    gEmoji.appendChild(o);
  }
  select.appendChild(gEmoji);
}

function fillOptions(select, values, { withNone } = {}) {
  select.innerHTML = "";
  if (withNone) select.appendChild(new Option("(none)", ""));
  for (const v of values) select.appendChild(new Option(v, v));
}
fillOptions(el.color, colorNames);
fillIconOptions(el.icon, iconNames);
fillOptions(el.page, CANVAS_PAGES.map((p) => p.key));
Array.from(el.page.options).forEach((opt, i) => (opt.text = CANVAS_PAGES[i].title));

el.feedbackbit.appendChild(new Option("(none)", ""));
for (let b = 0; b <= FEEDBACK_BIT_MAX; b++) el.feedbackbit.appendChild(new Option(String(b), String(b)));

// ---------------------------------------------------------------------
// State helpers
// ---------------------------------------------------------------------
function commandsOnPage(page) {
  return state.cfg.commands.filter((c) => c.page === page);
}
function findCommand(id) {
  return state.cfg.commands.find((c) => c.id === id) || null;
}
function markDirty() {
  state.dirty = true;
}

// ---------------------------------------------------------------------
// Rendering
// ---------------------------------------------------------------------
function imagesForRender() {
  const m = new Map();
  for (const [filename, entry] of state.images) {
    if (entry && entry.img) m.set(filename, entry.img);
  }
  return m;
}

// Icon artwork decodes asynchronously (data URIs still go through the
// image decoder), so the first paint after picking an icon can land before
// its bitmap is ready -- render.mjs calls this once decoding finishes.
render.setIconRepaint(() => renderCanvas());

function renderCanvas() {
  const pageInfo = CANVAS_PAGES.find((p) => p.key === state.page);
  const pageTitle = pageInfo ? effectivePageTitle(pageInfo.title, state.cfg.pageTitles, state.page) : "";
  render.draw(ctx, {
    cfg: state.cfg,
    page: state.page,
    pageTitle,
    selectedId: state.selectedId,
    dragPreview: state.drag && state.drag.kind ? { id: state.drag.id, ...state.drag.candidate, valid: state.drag.valid } : null,
    engaged: state.engaged,
    images: imagesForRender(),
  });
}

function refreshTopbar() {
  el.fileName.textContent = state.filename || "(unsaved)";
  el.dirtyDot.classList.toggle("dirty", state.dirty);
  // Session autosave (spec: "on every config mutation... persist to
  // localStorage" -- see this task's own header comment on why
  // refreshTopbar(), not fullRefresh()/refreshStatus() alone, is the actual
  // universal choke point): EVERY mutation handler in this file ends up
  // calling refreshTopbar() -- either directly (the Settings panel's
  // bindText/bindCheckbox, the page-title/status-item/error-label row
  // editors, the Model name field) or transitively via fullRefresh()
  // (labels/kind/color/icon/slot/page changes, add/delete, drag/resize
  // commit, image upload/clear) -- so one call here, debounced, is strictly
  // more complete than hooking fullRefresh()/refreshStatus() alone would be
  // (bindText/bindCheckbox call refreshTopbar() WITHOUT ever calling
  // refreshStatus(), since a settings field never affects cfg.commands
  // validity -- see wireSettingsForm()'s own bind* helpers).
  scheduleAutosave();
  // ...and keep this model's library entry current, so "which models do I
  // have" and "what's in them" can never drift apart (2026-08-05).
  scheduleLibraryAutosave();
  renderModelChip();
}

function refreshStatus() {
  const res = validate(state.cfg);
  if (res.ok) {
    el.statusbar.textContent = "Valid — " + state.cfg.commands.length + " command(s).";
    el.statusbar.className = "ok";
    el.statusbar.onclick = null;
  } else {
    const e = res.errors[0];
    el.statusbar.textContent = "Invalid: " + e.msg;
    el.statusbar.className = "error";
    el.statusbar.onclick = () => selectOffender(e);
  }
  applyExportGate(res.ok);
}

// Review finding (Task 2 follow-up): "Export/save disabled while invalid"
// was in the brief but never wired up. Save/Deploy/Download all gate on
// validate(state.cfg).ok (Open never does -- see exportGateState's own
// comment); `disabled` also gets a visible CSS class (index.html's
// `button:disabled` rule) since the native disabled look alone is easy to
// miss against this dark theme.
function applyExportGate(ok) {
  const gate = exportGateState(ok);
  el.btnOpen.disabled = !gate.open;
  el.btnSave.disabled = !gate.save;
  // Deploy additionally gates on browser support (Task 3: no
  // writable-directory fallback exists at all -- see deploy.mjs's own
  // isFSAccessSupported() comment); Download bundle stays available either
  // way (it has a webkitdirectory fallback for reading the source files --
  // see downloadBundle() below).
  el.btnDeploy.disabled = !gate.deploy || !deploySupported;
  el.btnDeployTarget.disabled = !deploySupported;
  el.btnDownload.disabled = !gate.download;
}

// Transient feedback for Open/Save/Deploy/Download (including deploy's own
// "N/total" per-file progress) -- a single small topbar element rather than
// borrowing the statusbar, which is reserved for cfg VALIDITY (see
// refreshStatus() above; stomping its text with "Saved." etc. would hide a
// real validation error).
//
// Trustworthy deploy (2026-08-05-droidix-deploy-trust), spec §5: `tone`
// (optional, only "warn" means anything today) toggles index.html's own
// `#io-status.warn` rule (amber, bold -- distinct from every other io-status
// message's dim gray) -- used for Save's silent-download fallback ("this
// did NOT update the sim") and a failed/unverified Deploy, so either reads
// as visually distinct from routine "Saved."/"Deployed." success text at a
// glance, not just via the words themselves. Always explicitly toggled
// (never just added) so a later plain setIoStatus(msg) call correctly
// clears a still-lingering warn style from an earlier message -- this
// single shared line has no other memory of its own "tone" otherwise.
function setIoStatus(msg, tone) {
  el.ioStatus.textContent = msg || "";
  el.ioStatus.classList.toggle("warn", tone === "warn");
}

function selectOffender(err) {
  const m = /^commands\[(\d+)\]/.exec(err.path || "");
  let cmd = null;
  if (m) {
    cmd = state.cfg.commands[Number(m[1])] || null;
  }
  if (!cmd) {
    const q = /'([^']+)'/.exec(err.msg || "");
    const candidates = [q && q[1], (err.msg || "").split(":")[0]];
    for (const cand of candidates) {
      if (cand && (cmd = findCommand(cand))) break;
    }
  }
  if (cmd) {
    if (CANVAS_PAGES.some((p) => p.key === cmd.page)) state.page = cmd.page;
    selectCommand(cmd.id);
  }
}

function refreshSlots() {
  const { slots } = buildSlotAssignments(state.cfg.commands, MAX_SLOTS);
  el.slotBanks.innerHTML = "";
  // One section per bank, because the bank is what the radio switches
  // between -- a flat run of 45 chips hides the boundary the user pays for.
  for (let bank = 1; bank <= BANKS; bank++) {
    const inBank = slots.filter((s) => bankFor(s.slot) === bank);
    const used = inBank.filter((s) => s.commands.length > 0).length;

    const section = document.createElement("div");
    section.className = "slot-bank";
    const head = document.createElement("div");
    head.className = "slot-bank-head";
    const name = document.createElement("span");
    name.textContent = `Bank ${bank}`;
    const count = document.createElement("span");
    count.className = "slot-bank-count";
    count.textContent = `${used} of ${SLOTS_PER_BANK} used`;
    head.append(name, count);
    section.appendChild(head);

    const grid = document.createElement("div");
    grid.className = "slot-bank-grid";
    for (const s of inBank) {
      const chip = document.createElement("div");
      chip.className = "slot-chip";
      chip.textContent = String(s.slot);
      const names = s.commands.map((c) => c.label || c.id).join(", ");
      chip.title = names
        ? `${names} — bank ${bank}, rung ${slotInBank(s.slot)}`
        : `Free — bank ${bank}, rung ${slotInBank(s.slot)}`;
      if (s.commands.length === 1) {
        chip.classList.add("used");
        chip.style.background = colorHex(s.commands[0].color);
      } else if (s.commands.length > 1) {
        chip.classList.add("used", "dupe");
        chip.style.background = "var(--crit)";
      }
      if (s.commands.length >= 1) {
        chip.addEventListener("click", () => {
          state.page = s.commands[0].page;
          selectCommand(s.commands[0].id);
        });
      }
      grid.appendChild(chip);
    }
    section.appendChild(grid);
    el.slotBanks.appendChild(section);
  }
}

// Protocol v2: feedback bit manager -- 16 chips (0-15), same visual idiom
// as the slot grid, over cmd.feedbackBit instead of cmd.slot.
function refreshFeedbackBits() {
  const { bits } = buildFeedbackBitAssignments(state.cfg.commands, FEEDBACK_BIT_MAX);
  el.feedbackbitGrid.innerHTML = "";
  for (const b of bits) {
    const chip = document.createElement("div");
    chip.className = "slot-chip";
    chip.textContent = String(b.bit);
    chip.title = b.commands.map((c) => c.label || c.id).join(", ") || "(unused)";
    if (b.commands.length === 1) {
      chip.classList.add("used");
      chip.style.background = colorHex(b.commands[0].color);
    } else if (b.commands.length > 1) {
      chip.classList.add("used", "dupe");
      chip.style.background = "var(--crit)";
    }
    if (b.commands.length >= 1) {
      chip.addEventListener("click", () => {
        state.page = b.commands[0].page;
        selectCommand(b.commands[0].id);
      });
    }
    el.feedbackbitGrid.appendChild(chip);
  }
}

// Rough hex-to-css lookup for slot/feedbackBit chips (from generated palette faces).
function colorHex(name) {
  return (faces[name] || faces.steel).face;
}

// key -> {row, titleInput, badge}. Built ONCE (buildPagesList, called at
// boot) rather than torn down and rebuilt on every refreshPages() call --
// refreshPages() runs after nearly every edit (fullRefresh()), and a
// rebuilt <input> would steal focus/reset the cursor position out from
// under the user mid-keystroke while renaming a tab (the exact same
// "don't stomp active typing" concern the property panel's plain text
// fields already solve by never being torn down either).
const pageRowEls = {};

function isPlainObject(v) {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

// storedPageTitle(key) -> string. cfg.pageTitles STARTS as `[]` (an empty
// ARRAY -- config.lua's C.defaults() / the generated snapshot's own
// empty-Lua-table convention, same as cfg.stats/scenes/announce/
// bandOverrides), not `{}` -- reading a string key off an empty array is
// harmless (returns undefined, falls through to "no override"), so this
// is safe to call before the user has ever renamed a tab.
function storedPageTitle(key) {
  const overrides = state.cfg.pageTitles;
  return isPlainObject(overrides) && typeof overrides[key] === "string" ? overrides[key] : "";
}

// setStoredPageTitle(key, value) -- the WRITE side needs more care than the
// read side: if cfg.pageTitles is still the initial empty ARRAY, assigning
// a string-keyed property onto it (`arr["sounds"] = "..."`) technically
// "works" in JS (arrays are objects) but codec.mjs's serializer branches
// on Array.isArray FIRST and only walks NUMERIC indices for an array, so a
// non-index property like that would silently vanish on save. Coerce to a
// plain object on first write instead.
function setStoredPageTitle(key, value) {
  if (!isPlainObject(state.cfg.pageTitles)) state.cfg.pageTitles = {};
  const trimmed = value.trim();
  if (trimmed === "") {
    delete state.cfg.pageTitles[key];
  } else {
    state.cfg.pageTitles[key] = value; // stored AS TYPED -- effectivePageTitle trims at read time
  }
}

function buildPagesList() {
  el.pagesList.innerHTML = "";
  for (const p of CANVAS_PAGES) {
    const row = document.createElement("div");
    row.className = "page-row";
    row.addEventListener("click", () => switchPage(p.key));

    const titleInput = document.createElement("input");
    titleInput.type = "text";
    titleInput.className = "page-title-input";
    titleInput.maxLength = 24;
    titleInput.placeholder = p.title; // built-in title shown as a hint when empty
    titleInput.title = `Page title for ${p.title} (blank = use "${p.title}")`;
    // Editing the title must never also switch pages (the row's own click
    // handler above would otherwise fire on every focus/click into the
    // field).
    titleInput.addEventListener("click", (e) => e.stopPropagation());
    titleInput.addEventListener("input", () => {
      setStoredPageTitle(p.key, titleInput.value);
      markDirty();
      renderCanvas(); // the header page-name slot reflects the new/reverted title live
      refreshTopbar();
      // Deliberately skip refreshStatus()/refreshSlots() (titles are
      // lenient -- never a validation concern) and skip re-touching
      // titleInput.value itself here (see the module-level comment above).
    });

    const badge = document.createElement("span");
    badge.className = "badge";

    row.append(titleInput, badge);
    el.pagesList.appendChild(row);
    pageRowEls[p.key] = { row, titleInput, badge };
  }
}

function refreshPages() {
  for (const p of CANVAS_PAGES) {
    const { row, titleInput, badge } = pageRowEls[p.key];
    row.classList.toggle("active", p.key === state.page);
    const count = commandsOnPage(p.key).length;
    badge.textContent = count === 0 ? "empty — won't appear" : String(count);
    // Never stomp the field while the user is actively typing in it (same
    // convention as the property panel's plain-input fields never being
    // re-synced from their own "change" handler).
    if (document.activeElement !== titleInput) {
      const stored = storedPageTitle(p.key);
      if (titleInput.value !== stored) titleInput.value = stored;
    }
  }
}

// ---------------------------------------------------------------------
// Status readouts editor (addendum, spec §3b) -- add/remove rows, each
// {source, label, format, header}. Rebuilt wholesale whenever the ARRAY
// LENGTH changes (add/remove is a deliberate discrete action, not a
// per-keystroke one); otherwise each row's own inputs are resynced only
// when NOT focused, same "don't stomp active typing" discipline the pages
// panel's title inputs already establish.
// ---------------------------------------------------------------------
let statusItemRowEls = []; // parallel to state.cfg.statusItems

function statusItemsArray() {
  if (!Array.isArray(state.cfg.statusItems)) state.cfg.statusItems = [];
  return state.cfg.statusItems;
}

function buildStatusItemRow(item, index) {
  const row = document.createElement("div");
  row.className = "status-item-row";

  const source = document.createElement("input");
  source.type = "text";
  source.placeholder = "Source";
  source.title = "Telemetry sensor name";

  const label = document.createElement("input");
  label.type = "text";
  label.placeholder = "Label";
  label.title = "Short eyebrow text (≤6 chars recommended)";

  const format = document.createElement("input");
  format.type = "text";
  format.placeholder = "%g";
  format.title = "Optional Lua string.format pattern (default %g)";

  const headerWrap = document.createElement("label");
  headerWrap.className = "checkbox-field";
  headerWrap.style.marginBottom = "0";
  const header = document.createElement("input");
  header.type = "checkbox";
  headerWrap.append(header, document.createTextNode("Hdr"));

  const remove = document.createElement("button");
  remove.type = "button";
  remove.className = "link-btn";
  remove.textContent = "✕";
  remove.title = "Remove this readout";

  function commit() {
    const arr = statusItemsArray();
    const cur = arr[index];
    if (!cur) return;
    cur.source = source.value;
    cur.label = label.value;
    if (format.value === "") delete cur.format;
    else cur.format = format.value;
    cur.header = header.checked;
    markDirty();
    renderCanvas();
    refreshTopbar();
    const v = validateStatusItem(cur);
    source.classList.toggle("invalid", !v.ok && (typeof cur.source !== "string" || cur.source === ""));
    label.classList.toggle("invalid", !v.ok && (typeof cur.label !== "string" || cur.label === ""));
  }
  source.addEventListener("input", commit);
  label.addEventListener("input", commit);
  format.addEventListener("input", commit);
  header.addEventListener("change", commit);
  remove.addEventListener("click", () => {
    statusItemsArray().splice(index, 1);
    markDirty();
    fullRefresh();
  });

  row.append(source, label, format, headerWrap, remove);
  return { row, source, label, format, header };
}

function refreshStatusItems() {
  const items = statusItemsArray();
  if (statusItemRowEls.length !== items.length) {
    el.statusItemsList.innerHTML = "";
    statusItemRowEls = items.map((item, i) => {
      const r = buildStatusItemRow(item, i);
      el.statusItemsList.appendChild(r.row);
      return r;
    });
  }
  items.forEach((item, i) => {
    const r = statusItemRowEls[i];
    if (!r) return;
    if (document.activeElement !== r.source && r.source.value !== (item.source || "")) r.source.value = item.source || "";
    if (document.activeElement !== r.label && r.label.value !== (item.label || "")) r.label.value = item.label || "";
    const fmt = typeof item.format === "string" ? item.format : "";
    if (document.activeElement !== r.format && r.format.value !== fmt) r.format.value = fmt;
    r.header.checked = !!item.header;
  });
}

el.statusItemsAdd.addEventListener("click", () => {
  statusItemsArray().push({ source: "", label: "", header: false });
  markDirty();
  fullRefresh();
});

// ---------------------------------------------------------------------
// Error labels editor (protocol v2, spec §4) -- a FIXED 16-row (bit 0-15)
// list, built once at boot (same "never torn down, resync value only"
// discipline as the pages panel's title inputs -- there's never an
// add/remove here, only editing). cfg.errorLabels is a sparse map, bit
// (as a STRING key -- see codec.mjs's own header comment: a non-sequential
// numeric-keyed Lua table collapses to string object-property keys once
// parsed) -> label text; a blank row means "no override, falls back to a
// generic 'Error N'" (main.lua's own computeErrorBitLabels).
// ---------------------------------------------------------------------
const errorLabelRowEls = {}; // bit -> input

function errorLabelsObject() {
  if (!isPlainObject(state.cfg.errorLabels)) state.cfg.errorLabels = {};
  return state.cfg.errorLabels;
}

function buildErrorLabelsList() {
  el.errorLabelsList.innerHTML = "";
  for (let bit = 0; bit <= FEEDBACK_BIT_MAX; bit++) {
    const row = document.createElement("div");
    row.className = "error-label-row";
    const num = document.createElement("span");
    num.className = "bit-num";
    num.textContent = String(bit);
    const input = document.createElement("input");
    input.type = "text";
    input.maxLength = 32;
    input.placeholder = `Error ${bit}`;
    input.addEventListener("input", () => {
      const labels = errorLabelsObject();
      const key = String(bit);
      if (input.value.trim() === "") delete labels[key];
      else labels[key] = input.value;
      markDirty();
      refreshTopbar();
    });
    row.append(num, input);
    el.errorLabelsList.appendChild(row);
    errorLabelRowEls[bit] = input;
  }
}

function refreshErrorLabels() {
  const labels = errorLabelsObject();
  for (let bit = 0; bit <= FEEDBACK_BIT_MAX; bit++) {
    const input = errorLabelRowEls[bit];
    if (!input || document.activeElement === input) continue;
    const v = typeof labels[String(bit)] === "string" ? labels[String(bit)] : "";
    if (input.value !== v) input.value = v;
  }
}

// ---------------------------------------------------------------------
// Custom image buttons (addendum 3): property-panel upload flow.
// ---------------------------------------------------------------------

function currentCommandRect(cmd) {
  if (!Number.isInteger(cmd.at) || !Number.isInteger(cmd.w) || !Number.isInteger(cmd.h)) return null;
  const { area, gap } = render.layout();
  return cellRect(area, cmd.at, cmd.w, cmd.h, gap);
}

function refreshImagePanel(cmd) {
  const rect = currentCommandRect(cmd);
  if (rect) {
    const size = imagesLib.recommendedImageSize(rect);
    el.imageSize.textContent = `Recommended size: ${size.w}×${size.h}px`;
  } else {
    el.imageSize.textContent = "";
  }
  if (cmd.image) {
    el.imageName.textContent = cmd.image + (state.images.has(cmd.image) ? "" : " (not uploaded this session — Deploy/Download will be missing it)");
    el.imageClear.hidden = false;
  } else {
    el.imageName.textContent = "";
    el.imageClear.hidden = true;
  }
}

el.imageUpload.addEventListener("click", () => {
  if (!state.selectedId) return;
  el.imageFile.click();
});

el.imageFile.addEventListener("change", async () => {
  const file = el.imageFile.files && el.imageFile.files[0];
  el.imageFile.value = "";
  const cmd = state.selectedId && findCommand(state.selectedId);
  if (!file || !cmd) return;
  try {
    await importImageForCommand(file, cmd);
  } catch (e) {
    setIoStatus("Image import failed: " + (e && e.message ? e.message : String(e)));
  }
});

el.imageClear.addEventListener("click", () => {
  withSelected((cmd) => {
    delete cmd.image;
    markDirty();
    syncPropertyPanel();
    fullRefresh();
  });
});

// importImageForCommand(file, cmd) -- the browser-only canvas resize step:
// decode the uploaded File into an <img>, compute the recommended EXACT
// pixel size for `cmd`'s current grid span (images.mjs's
// recommendedImageSize), draw it onto an offscreen canvas at that size per
// the chosen Stretch/Keep-aspect mode (images.mjs's fitImportRect -- the
// ENTIRE resize decision, pure/tested), export the canvas as a PNG blob,
// and store {bytes, img} in state.images under a sanitized, de-duplicated
// filename (images.mjs's sanitizeImageFilename/uniqueImageFilename). No
// decision logic lives in this function beyond "call the pure helpers and
// push pixels through a canvas" -- same pure/adapter split as every other
// browser-only function in this codebase.
async function importImageForCommand(file, cmd) {
  const rect = currentCommandRect(cmd);
  const target = rect ? imagesLib.recommendedImageSize(rect) : { w: 64, h: 64 };
  const dstW = Math.max(1, target.w);
  const dstH = Math.max(1, target.h);

  const dataUrl = await readFileAsDataURL(file);
  const img = await loadImageElement(dataUrl);

  const canvasEl = document.createElement("canvas");
  canvasEl.width = dstW;
  canvasEl.height = dstH;
  const c2d = canvasEl.getContext("2d");
  c2d.clearRect(0, 0, dstW, dstH);
  const mode = el.imageMode.value === "stretch" ? "stretch" : "keep-aspect";
  const { dx, dy, dw, dh } = imagesLib.fitImportRect(img.naturalWidth || img.width, img.naturalHeight || img.height, dstW, dstH, mode);
  c2d.drawImage(img, 0, 0, img.naturalWidth || img.width, img.naturalHeight || img.height, dx, dy, dw, dh);

  const blob = await new Promise((resolve) => canvasEl.toBlob(resolve, "image/png"));
  const bytes = new Uint8Array(await blob.arrayBuffer());

  const sanitized = imagesLib.sanitizeImageFilename(file.name);
  // A re-upload for the SAME command reuses its own prior filename (don't
  // orphan a new numbered variant every time the user re-picks a file for
  // one button) -- uniqueness is only enforced against every OTHER
  // filename already in the store.
  const existing = Array.from(state.images.keys()).filter((f) => f !== cmd.image);
  const filename = imagesLib.uniqueImageFilename(sanitized, existing);

  const storedImg = await loadImageElement(canvasEl.toDataURL("image/png"));
  state.images.set(filename, { bytes, img: storedImg });

  cmd.image = filename;
  markDirty();
  syncPropertyPanel();
  fullRefresh();
  // Session persistence (2026-08-05-droidix-session-persist): mirror the
  // upload into IndexedDB too, not just the in-memory store -- a page
  // refresh restores cfg.commands' own `image` filename reference (it's
  // ordinary cfg text, covered by the localStorage autosave already), but
  // the actual PNG bytes need their own persistence, since a Blob was never
  // JSON-safe to put in localStorage alongside cfgText. Best-effort/fire-
  // and-forget (same "never blocks the UI, worst case just doesn't survive
  // a refresh" spirit as the autosave's own try/catch) -- the in-memory
  // upload above already succeeded regardless of whether this one does.
  saveImageBlob(filename, blob).catch(() => {});
}

function readFileAsDataURL(file) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(reader.result);
    reader.onerror = () => reject(reader.error || new Error("Couldn't read file"));
    reader.readAsDataURL(file);
  });
}

function loadImageElement(src) {
  return new Promise((resolve, reject) => {
    const img = new Image();
    img.onload = () => resolve(img);
    img.onerror = () => reject(new Error("Couldn't decode image"));
    img.src = src;
  });
}

// ---------------------------------------------------------------------
// Session autosave / restore (2026-08-05-droidix-session-persist).
// User-reported: refreshing the page loses all changes -- this section is
// the ONLY place a browser storage API (localStorage/indexedDB) appears;
// every actual DECISION it makes (what to write, whether a stored snapshot
// is usable, "changed since last Save/Deploy", relative-time phrasing) is
// lib/session.mjs's own pure logic (node-tested, tests/test_session.mjs) --
// this code just calls it and does what it says, same pure/adapter split
// every other lib/*.mjs file in this app already follows.
// ---------------------------------------------------------------------

let autosaveTimer = null;

// scheduleAutosave() -- called from refreshTopbar() (see that function's
// own comment for why THAT is the actual universal mutation choke point,
// not just fullRefresh()/refreshStatus() as spec's own shorthand names it).
// Debounced (session.mjs's own AUTOSAVE_DEBOUNCE_MS, 300ms) so a drag/
// resize -- which calls renderCanvas() on every pointermove but only
// fullRefresh()/refreshTopbar() once, on drop -- was never actually at risk
// of thrashing in the first place; the debounce mainly protects a fast
// burst of separate discrete edits (e.g. typing a label character-by-
// character) from writing to localStorage on every keystroke.
function scheduleAutosave() {
  if (autosaveTimer !== null) clearTimeout(autosaveTimer);
  autosaveTimer = setTimeout(() => {
    autosaveTimer = null;
    persistSessionNow();
  }, session.AUTOSAVE_DEBOUNCE_MS);
}

// persistSessionNow() -- the actual localStorage write, session.mjs's own
// buildSnapshot() doing 100% of the "what does the JSON look like"
// decision. Wrapped in try/catch: localStorage.setItem can throw (quota
// exceeded, private-browsing lockouts in some browsers) -- autosave is
// lenient/best-effort by nature (the user's real deliverable is always
// Save/Deploy/Download, see this section's own header comment and
// README.md's "Your work is autosaved" paragraph), never something worth
// surfacing as an error interrupting editing.
function persistSessionNow() {
  try {
    const { json } = session.buildSnapshot({ cfg: state.cfg, model: state.model, trivia: state.trivia, now: Date.now() });
    localStorage.setItem(session.STORAGE_KEY, json);
  } catch {
    // best-effort -- see this function's own comment.
  }
}

// ---- Uploaded-image blob persistence (IndexedDB, via lib/idb.mjs) --------

let imageDbPromise = null;
// getImageDb() -- lazily opens (once per page load, then reused) the
// image-blob IndexedDB database at session.mjs's own IMAGE_DB_NAME/
// IMAGE_DB_VERSION/IMAGE_STORE_NAME coordinates, via lib/idb.mjs's generic
// openDatabase() (see that file's own header comment on why it's shared
// with deploy.mjs rather than a second hand-copied IndexedDB helper).
function getImageDb() {
  if (!imageDbPromise) {
    imageDbPromise = idb.openDatabase(session.IMAGE_DB_NAME, session.IMAGE_DB_VERSION, (db) => {
      if (!db.objectStoreNames.contains(session.IMAGE_STORE_NAME)) db.createObjectStore(session.IMAGE_STORE_NAME);
    });
  }
  return imageDbPromise;
}

// saveImageBlob(filename, blob) -- called by importImageForCommand() right
// after a fresh upload lands in the in-memory store (see that function's
// own comment); also usable standalone.
async function saveImageBlob(filename, blob) {
  const db = await getImageDb();
  await idb.idbSet(db, session.IMAGE_STORE_NAME, filename, blob);
}

// clearImageBlobs() -- wipes every persisted image blob: Discard session's
// own cleanup (discardSession() below), and Open's own "a freshly opened
// file replaces the session" guarantee (loadFromFile() below) -- without
// this, a stale blob from a PREVIOUS session could sit in IndexedDB
// indefinitely and, on some later boot, coincidentally collide with a new
// cfg's own same-named `image` reference that was never actually
// re-uploaded this session.
async function clearImageBlobs() {
  const db = await getImageDb();
  await idb.idbClear(db, session.IMAGE_STORE_NAME);
}

// restoreImagesFromDb() -- boot-time restore of every persisted blob into
// state.images (the SAME {bytes, img} shape importImageForCommand() itself
// builds, so render.mjs/deploy.mjs/zip.mjs need no restore-specific branch
// anywhere downstream). Async and NOT awaited by the boot sequence (see the
// Boot section at the bottom of this file) -- the synchronous parts of boot
// (restoring cfg/model from localStorage, wireSettingsForm(), the first
// fullRefresh()) never block on this; a re-render once it resolves is
// enough (a button whose image hasn't loaded yet just shows its normal
// face/bezel for a moment, the same lenient "image not in this session's
// store yet" fallback an opened file's own unre-uploaded images already
// use -- see refreshImageWarning()'s own comment). Best-effort: any failure
// (IndexedDB unavailable/blocked) leaves state.images empty, same as if
// nothing had ever been uploaded -- never thrown, never blocks boot.
async function restoreImagesFromDb() {
  try {
    const db = await getImageDb();
    const entries = await idb.idbGetAllEntries(db, session.IMAGE_STORE_NAME);
    for (const [filename, blob] of entries) {
      const dataUrl = await readFileAsDataURL(blob);
      const img = await loadImageElement(dataUrl);
      const bytes = new Uint8Array(await blob.arrayBuffer());
      state.images.set(filename, { bytes, img });
    }
    if (entries.length > 0) {
      renderCanvas();
      refreshImageWarning();
    }
  } catch {
    // best-effort -- see this function's own comment.
  }
}

// ---- Restore decision + "synced" fingerprint (beforeunload guard) --------

// restoreSessionFromStorage() -> {cfg, trivia, model, savedAt} | null
// Reads localStorage, hands the raw string to session.mjs's own
// restoreDecision() (the ENTIRE "is there a usable snapshot" decision --
// this function contributes no logic of its own beyond the try/catch
// around a storage API that can throw), and on a "restore" verdict runs
// `cfgText` through codec.mjs's parse()+model.mjs's migrate() -- EXACTLY
// loadFromFile()'s own parse-then-migrate order (see that function's own
// comment on why migrate must run before validate/anything else ever sees
// the value) -- so a restored session is validated, rendered, and can fail
// validation and still show the usual invalid-status banner exactly like
// an opened file would (spec §2: "if it fails validation still restore but
// show the error status as usual" falls out of reusing this exact
// codepath, no special-casing needed). `null` covers "nothing to restore"
// AND "the stored cfgText itself doesn't even parse as Lua" (extremely
// unlikely -- this app only ever WROTE it via codec.mjs's own serialize()
// -- but handled the same lenient way a corrupt localStorage entry is:
// fall back to defaults rather than crash boot).
function restoreSessionFromStorage() {
  let raw = null;
  try {
    raw = localStorage.getItem(session.STORAGE_KEY);
  } catch {
    raw = null;
  }
  const decision = session.restoreDecision(raw);
  if (decision.kind !== "restore") return null;
  let parsed;
  try {
    parsed = parse(decision.cfgText);
  } catch {
    return null;
  }
  migrate(parsed.value);
  return { cfg: parsed.value, trivia: parsed.trivia, model: decision.model, savedAt: decision.savedAt };
}

// updateSyncedFingerprint() -- called after every SUCCESSFUL Save (both the
// in-place-write and download-fallback branches)/Deploy/Download bundle
// (spec §3: "Clear the guard after Save/Deploy/Download") -- the CURRENT
// cfg+model now matches what was actually written out, so the beforeunload
// guard (below) goes quiet again until the next edit changes the live
// fingerprint away from this one.
function updateSyncedFingerprint() {
  state.syncedFingerprint = session.fingerprint(state.cfg, state.model);
}

// hasUnsyncedChanges() -> true when the live session has moved on from the
// last real output (Save/Deploy/Download). The beforeunload guard below
// applies the same comparison inline; the model library's own
// replace-the-editor actions ask this by name before discarding work.
function hasUnsyncedChanges() {
  return session.fingerprint(state.cfg, state.model) !== state.syncedFingerprint;
}

// beforeunload guard (spec §3): always registered (never added/removed per
// Save/Deploy) -- simpler and just as correct to always compare the LIVE
// fingerprint against state.syncedFingerprint on every unload attempt and
// only actually prompt when they differ, rather than toggling the listener
// itself on and off. A restored-but-unsaved session boots with
// syncedFingerprint left `null` (see state's own comment on that field),
// so this guard is ACTIVE immediately after a restore -- reminding the
// user their real output (a Save/Deploy/Download, not just the browser's
// own local storage) is still one click away, even though their edits
// themselves are in no danger of being lost to a refresh anymore.
window.addEventListener("beforeunload", (e) => {
  if (session.fingerprint(state.cfg, state.model) === state.syncedFingerprint) return;
  e.preventDefault();
  e.returnValue = "";
});

// showSessionBanner(savedAt) -- the persistent (not auto-hiding -- see
// index.html's own #session-banner, styled distinctly from both
// #statusbar, reserved for cfg VALIDITY, and #io-status, transient per-
// action feedback) banner spec §2 calls for: "Restored unsaved session
// (from <relative time>)" plus a "Discard session" link (wired separately,
// see el.sessionDiscard's own listener below).
function showSessionBanner(savedAt) {
  el.sessionBannerText.textContent = session.restoreStatusMessage(savedAt, Date.now());
  el.sessionBanner.hidden = false;
}

// discardSession() -- spec §2's "Discard session" link: clears BOTH halves
// of the persisted session (the localStorage snapshot AND every IndexedDB
// image blob -- leaving either behind would let a stale one resurface on a
// later boot) then reboots via a real page reload. A reload (rather than
// hand-resetting every `state` field back to newDefault() in place) is
// deliberate: this app's entire Boot section (below) already knows exactly
// how to construct a correct fresh-defaults session from an EMPTY storage
// state -- reusing that one true boot path via reload means Discard can
// never drift from what a genuinely-first-ever visit looks like, instead
// of maintaining a second, parallel "reset everything in memory" function
// that would have to be kept in lockstep with it by hand.
async function discardSession() {
  try {
    localStorage.removeItem(session.STORAGE_KEY);
  } catch {
    // best-effort -- see persistSessionNow()'s own comment.
  }
  try {
    await clearImageBlobs();
  } catch {
    // best-effort -- see restoreImagesFromDb()'s own comment.
  }
  // Discarding IS the explicit "yes, throw this away" confirmation --
  // updating the synced fingerprint first means the beforeunload guard
  // (still registered, and would otherwise still see the live in-memory
  // cfg as different from a `null` syncedFingerprint) doesn't turn right
  // around and ask the user to confirm the very reload their own Discard
  // click just requested.
  updateSyncedFingerprint();
  window.location.reload();
}
el.sessionDiscard.addEventListener("click", discardSession);

// ---------------------------------------------------------------------
// Property panel
// ---------------------------------------------------------------------

function syncPropertyPanel() {
  const cmd = state.selectedId && findCommand(state.selectedId);
  if (!cmd) {
    el.propEmpty.hidden = false;
    el.propFields.hidden = true;
    return;
  }
  el.propEmpty.hidden = true;
  el.propFields.hidden = false;
  el.label.value = cmd.label || "";
  el.kind.value = cmd.kind;
  el.color.value = cmd.color || "steel";
  el.icon.value = cmd.icon || "";
  el.page.value = cmd.page;

  const isLabelKind = cmd.kind === KIND.LABEL;
  const isState = cmd.kind === KIND.STATE;

  // Protocol v2 (spec §1b): a label element has no slot/feedbackBit/icon/
  // image at all -- color is reinterpreted as a TEXT tint, not a face.
  el.slotWrap.hidden = isLabelKind;
  el.iconWrap.hidden = isLabelKind;
  el.imageWrap.hidden = isLabelKind;
  el.feedbackbitWrap.hidden = !isState;
  el.engagedWrap.hidden = !isState;
  el.colorLabel.textContent = isLabelKind ? "Text color" : "Color";
  el.slotLabel.textContent = `Slot (1-${MAX_SLOTS})`;

  if (!isLabelKind) {
    el.slot.value = Number.isInteger(cmd.slot) ? cmd.slot : "";
    // Say what this slot actually puts on the wire, so a value read off the
    // robot's serial log can be traced back to a button without a lookup table.
    if (Number.isInteger(cmd.slot) && cmd.slot >= 1 && cmd.slot <= MAX_SLOTS) {
      const wire = wireValuesFor(cmd.slot);
      el.slotWire.textContent =
        `Bank ${bankFor(cmd.slot)}, rung ${slotInBank(cmd.slot)} — ` +
        `sends ${wire.ladder} on the command channel, ${wire.alt} on the bank channel.`;
    } else {
      el.slotWire.textContent = "";
    }
    refreshImagePanel(cmd);
  }
  if (isState) {
    el.feedbackbit.value = Number.isInteger(cmd.feedbackBit) ? String(cmd.feedbackBit) : "";
    el.engaged.checked = state.engaged.has(cmd.id);
  }
}

function fullRefresh() {
  renderCanvas();
  refreshStatus();
  refreshSlots();
  refreshFeedbackBits();
  renderPageTabs();
  refreshPages();
  refreshStatusItems();
  refreshErrorLabels();
  refreshImageWarning();
  refreshTopbar();
}

// Addendum 3 (spec: "Save-of-cfg alone warns if referenced images aren't
// yet deployed"): a lightweight, ALWAYS-ON check (not just at Save time --
// surfacing it continuously is strictly more informative and costs nothing
// extra to compute) appended to the io-status line whenever the current cfg
// references an image filename not currently in the in-memory store
// (images.mjs's missingImages -- e.g. a freshly opened file whose images
// were never re-uploaded this session). Never blocks Save/Deploy/Download
// (lenient, same spirit as statusItems' validation) -- purely
// informational. Cleared once every referenced image is present.
//
// Review finding (post-Task-3): this check can ONLY ever see "is this
// filename in THIS SESSION's in-memory store", never "has it already been
// deployed to the target directory at some point" -- checking a session
// that opened an already-deployed model's own cfg file back up, with no
// re-uploads, would otherwise read as "these images are missing" when
// they're actually sitting fine on disk at the deploy target already.
// There's no cheap way to answer "is it on the target" without an async
// directory read on every refresh (a real target handle may not even be
// granted yet), so the wording below is scoped precisely to what this
// function actually knows -- a SESSION fact, not a DEPLOYMENT fact -- and
// explains what Deploy/Download bundle's own behavior is in either case.
//
// Bug fix (found via this task's own Playwright self-check,
// 2026-08-05-droidix-session-persist): "Cleared once every referenced image
// is present" above was always the INTENDED behavior, but the code never
// actually did that -- it only ever SET the io-status line, never cleared
// it back once `missing` dropped to zero, so the note could linger stale
// forever after whatever made it inaccurate (most visibly with this task's
// own restoreImagesFromDb(): a restored session's images finish loading
// from IndexedDB a moment after boot's own first refreshImageWarning() call
// already printed "not uploaded in this session", and without this fix that
// message never went away even though the image WAS there all along).
// `lastImageWarningActive` scopes the clear to "the last thing this
// function itself wrote" so it can never clobber an unrelated in-flight
// io-status message from Open/Save/Deploy/Download (setIoStatus() is a
// shared single-line surface -- see that function's own comment).
let lastImageWarningActive = false;
function refreshImageWarning() {
  const missing = imagesLib.missingImages(state.cfg, state.images.keys());
  if (missing.length > 0) {
    setIoStatus(`Note: ${missing.length} image(s) referenced but not uploaded in this session (${missing.join(", ")}) — Deploy/Download bundle carries only session-uploaded images; if these were already deployed previously, they're unaffected.`);
    lastImageWarningActive = true;
  } else if (lastImageWarningActive) {
    setIoStatus("");
    lastImageWarningActive = false;
  }
}

// ---------------------------------------------------------------------
// Selection / page switching
// ---------------------------------------------------------------------
function selectCommand(id) {
  state.selectedId = id;
  syncPropertyPanel();
  // Clicking a button on the console IS the request to edit it, so bring
  // the Button pane forward instead of leaving the user on whichever tab
  // they happened to be reading.
  revealElementPane();
  fullRefresh();
}
function clearSelection() {
  state.selectedId = null;
  syncPropertyPanel();
  fullRefresh();
}
function switchPage(page) {
  state.page = page;
  state.selectedId = null;
  syncPropertyPanel();
  fullRefresh();
}

// cyclePageNameTap() -- mirrors main.lua's own cyclePageNameTap: advances
// to the next canvas page, wrapping around; no-op on a single-page config.
// This REPLACES the old tab-rail per-tab click routing entirely (the rail
// itself is gone, spec §5b) -- the header's page-name slot is now the
// canvas's own click-to-cycle hotspot, same control surface the real radio
// exposes.
function cyclePageNameTap() {
  if (CANVAS_PAGES.length <= 1) return;
  const idx = CANVAS_PAGES.findIndex((p) => p.key === state.page);
  const next = CANVAS_PAGES[(idx + 1) % CANVAS_PAGES.length];
  switchPage(next.key);
}

// ---------------------------------------------------------------------
// Canvas pointer interaction
// ---------------------------------------------------------------------
function canvasPoint(evt) {
  const r = canvas.getBoundingClientRect();
  // The canvas scales down to fit narrow windows (CSS max-width), so a
  // pointer position in DISPLAYED pixels has to be converted back into the
  // logical 784x426 space every hit-test and drag uses. At full size both
  // ratios are 1 and this is a no-op.
  const sx = r.width > 0 ? render.W / r.width : 1;
  const sy = r.height > 0 ? render.H / r.height : 1;
  return { x: (evt.clientX - r.left) * sx, y: (evt.clientY - r.top) * sy };
}

function hitSelectedHandle(px, py) {
  if (!state.selectedId) return null;
  const cmd = findCommand(state.selectedId);
  if (!cmd || cmd.page !== state.page) return null;
  if (!Number.isInteger(cmd.at) || !Number.isInteger(cmd.w) || !Number.isInteger(cmd.h)) return null;
  const { area, gap } = render.layout();
  const rect = cellRect(area, cmd.at, cmd.w, cmd.h, gap);
  const points = render.handlePoints(rect);
  // Tolerance radius around each drawn handle's own center -- deliberately
  // a bit more generous than the drawn HANDLE_SIZE/2 (4px) so a handle stays
  // easy to grab (touch-friendly) without the hit box visually overflowing
  // its neighbor at the grid's minimum cell spacing.
  const tolerance = render.HANDLE_SIZE;
  for (const h of HANDLES) {
    const [hx, hy] = points[h];
    if (Math.abs(px - hx) <= tolerance && Math.abs(py - hy) <= tolerance) return h;
  }
  return null;
}

// pageNameHotspotAt(px, py) -- hit-test against render.mjs's own
// pageNameRect() (shared geometry with drawHeader's own draw call, same
// "undrawn must never be tappable" discipline the real radio's
// CP.pageNameRect pairing establishes).
function pageNameHotspotAt(px, py) {
  const r = render.pageNameRect();
  return px >= r.x && px < r.x + r.w && py >= r.y && py < r.y + r.h;
}

canvas.addEventListener("pointerdown", (evt) => {
  const { x, y } = canvasPoint(evt);

  if (pageNameHotspotAt(x, y)) {
    cyclePageNameTap();
    return;
  }

  const { area, gap } = render.layout();
  if (y < area.y || y >= area.y + area.h) return; // header: nothing else clickable

  const handle = hitSelectedHandle(x, y);
  const selCmd = state.selectedId && findCommand(state.selectedId);
  if (handle && selCmd) {
    canvas.setPointerCapture(evt.pointerId);
    state.drag = { kind: "resize", id: selCmd.id, handle, startX: x, startY: y, orig: { at: selCmd.at, w: selCmd.w, h: selCmd.h }, candidate: { at: selCmd.at, w: selCmd.w, h: selCmd.h }, valid: true };
    return;
  }

  const hit = hitTest(commandsOnPage(state.page), area, gap, x, y);
  if (hit) {
    selectCommand(hit.id);
    if (Number.isInteger(hit.at) && Number.isInteger(hit.w) && Number.isInteger(hit.h)) {
      canvas.setPointerCapture(evt.pointerId);
      state.drag = { kind: "move", id: hit.id, startX: x, startY: y, orig: { at: hit.at, w: hit.w, h: hit.h }, candidate: { at: hit.at, w: hit.w, h: hit.h }, valid: true };
    }
    return;
  }

  // Empty cell: add a new button.
  const atGuess = cellAt(area, gap, x, y);
  const created = createButton(state.cfg.commands, state.page, atGuess);
  if (!created) {
    el.statusbar.textContent = "Can't add a button here: page full or no free slot left.";
    el.statusbar.className = "error";
    return;
  }
  state.cfg.commands.push(created);
  markDirty();
  selectCommand(created.id);
});

canvas.addEventListener("pointermove", (evt) => {
  const { x, y } = canvasPoint(evt);

  if (!state.drag) {
    // Hover feedback: resize cursor over a handle, pointer over the
    // page-name hotspot, else default.
    const handle = hitSelectedHandle(x, y);
    canvas.style.cursor = handle ? HANDLE_CURSOR[handle] : pageNameHotspotAt(x, y) ? "pointer" : "default";
    return;
  }

  const d = state.drag;
  const { area, gap } = render.layout();
  const dx = x - d.startX;
  const dy = y - d.startY;
  const others = commandsOnPage(state.page);

  let candidate;
  if (d.kind === "move") {
    const at = dragMoveAt(area, gap, d.orig, dx, dy);
    candidate = { at, w: d.orig.w, h: d.orig.h };
  } else {
    candidate = resizePlacement(d.orig, d.handle, dx, dy, area, gap);
  }
  d.candidate = candidate;
  d.valid = isValidPlacement(others, d.id, candidate);
  renderCanvas();
});

function endDrag() {
  const d = state.drag;
  if (!d) return;
  state.drag = null;
  if (d.valid && (d.candidate.at !== d.orig.at || d.candidate.w !== d.orig.w || d.candidate.h !== d.orig.h)) {
    state.cfg.commands = withPlacement(state.cfg.commands, d.id, d.candidate);
    markDirty();
  }
  fullRefresh();
}
canvas.addEventListener("pointerup", endDrag);
canvas.addEventListener("pointercancel", endDrag);

window.addEventListener("keydown", (evt) => {
  if ((evt.key === "Delete" || evt.key === "Backspace") && state.selectedId) {
    // Review fix (minor): the deploy confirm dialog has no real focus trap
    // (disclosed gap, trustworthy deploy 2026-08-05-droidix-deploy-trust --
    // its own overlay blocks POINTER interaction with the canvas behind it,
    // but never claimed to block keyboard input reaching a still-selected
    // canvas element). Suppressing Delete/Backspace specifically while the
    // dialog is open is a cheap, targeted reinforcement of that gap for the
    // one destructive action reachable this way -- editing the selected
    // element's OTHER fields while the dialog is up was already unreachable
    // (the property panel isn't focusable through a hidden/dimmed overlay
    // without a click, and this listener only ever handles Delete/Backspace
    // to begin with).
    if (!el.deployModalOverlay.hidden) return;
    const tag = document.activeElement && document.activeElement.tagName;
    if (tag === "INPUT" || tag === "SELECT" || tag === "TEXTAREA") return;
    state.cfg.commands = deleteCommand(state.cfg.commands, state.selectedId);
    markDirty();
    clearSelection();
  }
});

// ---------------------------------------------------------------------
// Property panel wiring
// ---------------------------------------------------------------------
function withSelected(fn) {
  const cmd = state.selectedId && findCommand(state.selectedId);
  if (!cmd) return;
  fn(cmd);
}

el.label.addEventListener("input", () => {
  withSelected((cmd) => {
    cmd.label = el.label.value;
    markDirty();
    fullRefresh();
  });
});

el.kind.addEventListener("change", () => {
  withSelected((cmd) => {
    const next = applyKindChange(cmd, state.cfg.commands, el.kind.value);
    state.cfg.commands = state.cfg.commands.map((c) => (c.id === cmd.id ? next : c));
    markDirty();
    syncPropertyPanel();
    fullRefresh();
  });
});

el.color.addEventListener("change", () => {
  withSelected((cmd) => {
    cmd.color = el.color.value;
    markDirty();
    fullRefresh();
  });
});

el.icon.addEventListener("change", () => {
  withSelected((cmd) => {
    if (el.icon.value) cmd.icon = el.icon.value;
    else delete cmd.icon;
    markDirty();
    fullRefresh();
  });
});

el.slot.addEventListener("input", () => {
  withSelected((cmd) => {
    const v = parseInt(el.slot.value, 10);
    if (Number.isFinite(v)) cmd.slot = v;
    else delete cmd.slot; // never store `slot: undefined` -- codec.mjs can't serialize it
    markDirty();
    fullRefresh();
  });
});

el.feedbackbit.addEventListener("change", () => {
  withSelected((cmd) => {
    if (el.feedbackbit.value === "") delete cmd.feedbackBit;
    else cmd.feedbackBit = parseInt(el.feedbackbit.value, 10);
    markDirty();
    fullRefresh();
  });
});

el.engaged.addEventListener("change", () => {
  withSelected((cmd) => {
    if (el.engaged.checked) state.engaged.add(cmd.id);
    else state.engaged.delete(cmd.id);
    renderCanvas();
  });
});

el.page.addEventListener("change", () => {
  withSelected((cmd) => {
    const destPage = el.page.value;
    if (destPage === cmd.page) return;
    cmd.page = destPage;
    if (Number.isInteger(cmd.at) && Number.isInteger(cmd.w) && Number.isInteger(cmd.h)) {
      // commandsOnPage(destPage) already includes `cmd` itself (its `page`
      // was just set above) -- isValidPlacement's own withPlacement can
      // then actually find and substitute its entry by id, unlike passing
      // a siblings-only list it could never match against.
      const destCommands = commandsOnPage(destPage);
      if (!isValidPlacement(destCommands, cmd.id, { at: cmd.at, w: cmd.w, h: cmd.h })) {
        const others = destCommands.filter((c) => c.id !== cmd.id);
        const at = addButtonPlacement(others, cmd.at);
        if (at !== null) cmd.at = at;
      }
    }
    markDirty();
    state.page = destPage;
    syncPropertyPanel();
    fullRefresh();
  });
});

el.del.addEventListener("click", () => {
  withSelected((cmd) => {
    state.cfg.commands = deleteCommand(state.cfg.commands, cmd.id);
    markDirty();
    clearSelection();
  });
});

// ---------------------------------------------------------------------
// Settings form wiring
//
// Task 3 review finding (found via this task's own Playwright self-check,
// not a pre-existing test): every bind* function's `get`/`set` closures
// must read/write through `state.cfg` LIVE (never a `cfg` local captured
// once at wireSettingsForm()-call time) -- Open (this task) reassigns
// `state.cfg` to a brand-new parsed object, and a closure over the OLD
// object would keep showing/editing that stale, now-orphaned cfg forever
// after the first Open. `settingsBindings` + refreshSettingsForm() below is
// the other half of the fix: re-apply every field's displayed value from
// the (possibly brand-new) `state.cfg` right after a load -- skipping any
// field the user currently has focus in, for the same reason.
//
// Protocol v2 (Task 3): the two Ch: Mode A/Mode B channel-number fields are
// GONE -- CH9/CH10 are freed, config.lua's own C.defaults().channels no
// longer carries modeA/modeB at all (Task 1/2's own repo-wide rename).
// Two new source-name text fields (stateFeedback, errorFlags) replace them
// in spirit -- the S.Port telemetry suite's own picker fields (spec §3).
// ---------------------------------------------------------------------
const settingsBindings = []; // [{input, apply()}]

function bindNumber(input, get, set, opts) {
  settingsBindings.push({ input, apply: () => (input.value = get()) });
  input.value = get();
  input.addEventListener("input", () => {
    const v = parseSettingsNumber(input.value, opts);
    if (v !== undefined) {
      set(v);
      markDirty();
      refreshStatus();
      refreshTopbar();
    }
  });
}
function bindText(input, get, set) {
  settingsBindings.push({ input, apply: () => (input.value = get()) });
  input.value = get();
  input.addEventListener("input", () => {
    set(input.value);
    markDirty();
    refreshTopbar();
  });
}
function bindCheckbox(input, get, set) {
  settingsBindings.push({ input, apply: () => (input.checked = get()) });
  input.checked = get();
  input.addEventListener("change", () => {
    set(input.checked);
    markDirty();
    refreshTopbar();
  });
}

// bindSelect: the <select> twin of bindCheckbox/bindText above, plus a
// full canvas repaint -- these bindings drive how buttons are DRAWN, not
// just what gets serialised.
function bindSelect(el, get, set) {
  if (!el) return;
  settingsBindings.push({ input: el, apply: () => (el.value = get()) });
  el.value = get();
  el.addEventListener("change", () => {
    set(el.value);
    markDirty();
    refreshTopbar();
    renderCanvas();
  });
}

function refreshSettingsForm() {
  for (const b of settingsBindings) {
    if (document.activeElement !== b.input) b.apply();
  }
}

function wireSettingsForm() {
  // Channel numbers are integers on the radio side (ETHOS's own
  // form.addNumberField for these fields, main.lua's buildSettingsForm, is
  // an INTEGER field) -- {integer: true} rounds a typed fractional value
  // (the HTML inputs have no `step` to stop one) to the nearest whole
  // channel number before it ever reaches state.cfg.
  bindNumber($("set-ch-cmd"), () => state.cfg.channels.cmd, (v) => (state.cfg.channels.cmd = v), { integer: true });
  bindNumber($("set-ch-arg"), () => state.cfg.channels.arg, (v) => (state.cfg.channels.arg = v), { integer: true });
  bindNumber($("set-ch-alt"), () => state.cfg.channels.alt, (v) => (state.cfg.channels.alt = v), { integer: true });
  bindText($("set-src-batt1"), () => state.cfg.sources.batt1 || "", (v) => (state.cfg.sources.batt1 = v));
  bindText($("set-src-batt2"), () => state.cfg.sources.batt2 || "", (v) => (state.cfg.sources.batt2 = v));
  bindText($("set-src-rssi"), () => state.cfg.sources.rssi || "", (v) => (state.cfg.sources.rssi = v));
  bindText($("set-src-drive"), () => state.cfg.sources.drive || "", (v) => (state.cfg.sources.drive = v));
  bindText($("set-src-pageswitch"), () => state.cfg.sources.pageSwitch || "", (v) => (state.cfg.sources.pageSwitch = v));
  bindText($("set-src-statefeedback"), () => state.cfg.sources.stateFeedback || "", (v) => (state.cfg.sources.stateFeedback = v));
  bindText($("set-src-errorflags"), () => state.cfg.sources.errorFlags || "", (v) => (state.cfg.sources.errorFlags = v));
  bindNumber($("set-batt-low"), () => state.cfg.batt.low, (v) => (state.cfg.batt.low = v));
  bindNumber($("set-batt-critical"), () => state.cfg.batt.critical, (v) => (state.cfg.batt.critical = v));
  bindNumber($("set-batt-hyst"), () => state.cfg.batt.hyst, (v) => (state.cfg.batt.hyst = v));
  bindCheckbox($("set-debug"), () => !!state.cfg.debugOverlay, (v) => (state.cfg.debugOverlay = v));
  bindSelect($("set-hold-timeout"),
    () => String(state.cfg.holdTimeoutMs || 1500),
    (v) => (state.cfg.holdTimeoutMs = Number(v)));

  // Button look (2026-08-05). Unlike every other setting here these change
  // what the CANVAS draws, so each one repaints rather than only marking
  // the config dirty -- the preview is the whole point of choosing a look.
  bindSelect($("set-btn-style"), () => state.cfg.buttonStyle || "chamfer", (v) => {
    state.cfg.buttonStyle = v;
    syncOutlineOptionsVisibility();
  });
  bindSelect($("set-outline-width"), () => state.cfg.outlineWidth || "thin", (v) => (state.cfg.outlineWidth = v));
  bindSelect($("set-outline-bg"), () => state.cfg.outlineBg || "card", (v) => (state.cfg.outlineBg = v));
  syncOutlineOptionsVisibility();
}

// The two outline-only controls are hidden for the styles that ignore
// them -- showing a disabled "border width" next to a filled plate invites
// the reasonable-but-wrong conclusion that the setting is broken.
function syncOutlineOptionsVisibility() {
  const outlined = (state.cfg.buttonStyle || "chamfer") === "outline";
  const row = $("outline-only");
  if (row) row.hidden = !outlined;
  const hint = $("look-hint");
  if (hint) {
    hint.textContent = outlined
      ? "Border colour comes from each button's own Color."
      : "Face colour comes from each button's own Color.";
  }
}



// ---------------------------------------------------------------------
// Shell: page tabs above the console, inspector tabs beside it
// (2026-08-05 redesign). The nine stacked panels became four panes, and
// the console's own page switcher moved to where it navigates.
// ---------------------------------------------------------------------

function renderPageTabs() {
  if (!el.pageTabs) return;
  el.pageTabs.innerHTML = "";
  for (const p of CANVAS_PAGES) {
    const title = effectivePageTitle(p.title, state.cfg.pageTitles, p.key);
    const count = (state.cfg.commands || []).filter((c) => c && c.page === p.key).length;
    const b = document.createElement("button");
    b.type = "button";
    b.setAttribute("aria-current", p.key === state.page ? "true" : "false");
    b.appendChild(document.createTextNode(title));
    const n = document.createElement("span");
    n.className = "count";
    n.textContent = String(count);
    b.appendChild(n);
    b.addEventListener("click", () => switchPage(p.key));
    el.pageTabs.appendChild(b);
  }
}

function showInspectorPane(paneId) {
  for (const tab of el.inspectorTabs.querySelectorAll(".itab")) {
    const on = tab.dataset.pane === paneId;
    tab.setAttribute("aria-selected", on ? "true" : "false");
    const pane = document.getElementById(tab.dataset.pane);
    if (pane) pane.hidden = !on;
  }
}

if (el.inspectorTabs) {
  el.inspectorTabs.addEventListener("click", (e) => {
    const tab = e.target.closest(".itab");
    if (tab) showInspectorPane(tab.dataset.pane);
  });
}

// Selecting a button on the canvas is a request to edit it, so bring the
// Button pane forward rather than leaving the user on whichever tab they
// were reading.
function revealElementPane() {
  showInspectorPane("pane-element");
}


// ---------------------------------------------------------------------
// Model identity (2026-08-05 simplification)
// ---------------------------------------------------------------------
// One idea of "the model you are editing", visible at all times in the
// header and switchable from there. Editing keeps the library entry up to
// date automatically, so there is no separate "save to library" step to
// forget -- the library IS the set of models, and a radio update just picks
// which of them to copy.

function currentModelName() {
  return (state.model || "").trim();
}

function renderModelChip() {
  if (!el.modelCurrent) return;
  const name = currentModelName();
  el.modelCurrent.textContent = name === "" ? "Untitled" : name;
}

function renderModelMenu() {
  if (!el.modelMenuList) return;
  el.modelMenuList.innerHTML = "";
  if (libraryEntries.length === 0) {
    const hint = document.createElement("div");
    hint.className = "hint-text";
    hint.textContent = "Name this console with Rename, and it becomes your first model.";
    el.modelMenuList.appendChild(hint);
    return;
  }
  const nowMs = Date.now();
  const currentKey = library.modelKey(currentModelName());
  for (const entry of libraryEntries) {
    const s = library.entrySummary(entry, nowMs);
    const b = document.createElement("button");
    b.type = "button";
    b.setAttribute("aria-current", s.key === currentKey ? "true" : "false");
    b.appendChild(document.createTextNode(s.name));
    const meta = document.createElement("span");
    meta.className = "model-meta";
    meta.textContent = `${s.buttons} buttons`;
    b.appendChild(meta);
    b.addEventListener("click", () => {
      if (el.modelMenu) el.modelMenu.open = false;
      if (s.key !== currentKey) loadModelFromLibrary(entry.key);
    });
    el.modelMenuList.appendChild(b);
  }
}

// Rename doubles as "name this console": an untitled config becomes a real
// model the moment it has a name, which is the only step between opening
// the tool and being able to update a radio.
async function renameCurrentModel() {
  if (el.modelMenu) el.modelMenu.open = false;
  const before = currentModelName();
  const typed = window.prompt("Name for this model (this is the name on the radio):", before);
  if (typed === null) return;
  const others = new Set(libraryEntries.map((e) => e.key).filter((k) => k !== library.modelKey(before)));
  const check = library.validateModelName(typed, others);
  if (!check.ok) {
    setIoStatus(check.reason, "warn");
    return;
  }
  const oldKey = library.modelKey(before);
  state.model = typed.trim();
  el.modelName.value = state.model;
  renderModelChip();
  // A rename moves the library entry rather than leaving a stale twin
  // behind under the old name.
  if (oldKey && oldKey !== check.key && libraryEntries.some((e) => e.key === oldKey)) {
    try { await library.deleteEntry(oldKey); } catch { /* best-effort */ }
  }
  await saveCurrentToLibrary({ silent: true });
  refreshTopbar();
  setIoStatus(`Now editing "${state.model}".`);
}

// Keep the library entry for the current model current, debounced alongside
// the session autosave. Only ever touches a NAMED model -- an untitled
// scratch config is not silently added to the library.
let libraryAutosaveTimer = null;
function scheduleLibraryAutosave() {
  if (currentModelName() === "") return;
  if (libraryAutosaveTimer !== null) clearTimeout(libraryAutosaveTimer);
  libraryAutosaveTimer = setTimeout(() => {
    libraryAutosaveTimer = null;
    saveCurrentToLibrary({ silent: true, overwrite: true }).catch(() => {});
  }, 600);
}

// ---------------------------------------------------------------------
// Model library (2026-08-05): the local list of models this configurator
// knows about, and the source of the deploy dialog's per-model selection.
// Every decision (naming, summaries, ordering, what a deploy writes) lives
// in lib/library.mjs; this section is DOM + IndexedDB glue only.
// ---------------------------------------------------------------------

let libraryEntries = [];          // library.mjs entries, sorted
let deploySelection = new Set();  // keys ticked for the next deploy

async function refreshLibrary() {
  libraryEntries = await library.listEntries();
  // Default the deploy selection to every known model the first time, and
  // otherwise drop keys that no longer exist -- a stale tick must never
  // silently deploy (or fail to deploy) something the list doesn't show.
  const known = new Set(libraryEntries.map((e) => e.key));
  if (deploySelection.size === 0) {
    deploySelection = new Set(known);
  } else {
    for (const k of [...deploySelection]) if (!known.has(k)) deploySelection.delete(k);
  }
  renderLibrary();
  renderModelChip();
  renderModelMenu();
}

function renderLibrary() {
  const list = el.modelsList;
  if (!list) return;
  list.innerHTML = "";
  if (libraryEntries.length === 0) {
    const empty = document.createElement("div");
    empty.className = "hint-text";
    empty.textContent = "No models yet. Lay out a console, name it above, then “Save current model”.";
    list.appendChild(empty);
    return;
  }
  const nowMs = Date.now();
  const currentKey = library.modelKey(state.model);
  for (const entry of libraryEntries) {
    const s = library.entrySummary(entry, nowMs);
    const row = document.createElement("div");
    row.className = "model-row" + (s.key === currentKey ? " current" : "");

    const name = document.createElement("span");
    name.className = "model-name";
    name.textContent = s.name;
    row.appendChild(name);

    const meta = document.createElement("span");
    meta.className = "model-meta";
    meta.textContent = `${s.filename} · ${s.buttons} buttons · ${s.updatedLabel}`;
    row.appendChild(meta);

    const spacer = document.createElement("span");
    spacer.className = "spacer";
    row.appendChild(spacer);

    const load = document.createElement("button");
    load.type = "button";
    load.textContent = "Open";
    load.title = "Load this model into the editor";
    load.addEventListener("click", () => loadModelFromLibrary(entry.key));
    row.appendChild(load);

    const del = document.createElement("button");
    del.type = "button";
    del.textContent = "Delete";
    del.title = "Remove this model from the library (does not touch the radio)";
    del.addEventListener("click", () => deleteModelFromLibrary(entry.key, s.name));
    row.appendChild(del);

    list.appendChild(row);
  }
}

// Saving the editor's current config into the library, under the Model
// name. Overwriting an entry of the same name is the EXPECTED case (that's
// how you update a model), so it confirms rather than refusing -- but it
// says which one, because the name field is edited freely elsewhere.
async function saveCurrentToLibrary(opts) {
  const { silent = false, overwrite = false } = opts || {};
  const check = library.validateModelName(state.model);
  if (!check.ok) {
    if (!silent) setIoStatus(check.reason, "warn");
    return;
  }
  const existing = libraryEntries.find((e) => e.key === check.key);
  // Keeping a named model current is the expected behaviour now (the
  // library IS the set of models), so an autosave never asks; only an
  // explicit action against an existing entry confirms.
  if (existing && !overwrite && !silent &&
      !window.confirm(`Update "${existing.name}" with what's on screen?`)) return;

  const entry = library.makeEntry({
    name: state.model,
    cfg: structuredClone(state.cfg),
    trivia: state.trivia,
    nowMs: Date.now(),
  });
  try {
    await library.putEntry(entry);
    deploySelection.add(entry.key);
    await refreshLibrary();
    if (!silent) setIoStatus(`Saved "${entry.name}".`);
  } catch (e) {
    if (!silent) setIoStatus("Couldn't save this model: " + errMessage(e), "warn");
  }
}

async function loadModelFromLibrary(key) {
  const entry = await library.getEntry(key);
  if (!entry) {
    setIoStatus("That model is no longer in the library.", "warn");
    await refreshLibrary();
    return;
  }
  if (hasUnsyncedChanges() && !window.confirm("Replace the config in the editor? Unsaved edits will be lost.")) return;
  state.cfg = structuredClone(entry.cfg);
  state.trivia = entry.trivia === null ? undefined : entry.trivia;
  state.model = entry.name;
  el.modelName.value = entry.name;
  state.selectedId = null;
  // Same synchronous session replace Open uses -- see loadFromFile().
  if (autosaveTimer) { clearTimeout(autosaveTimer); autosaveTimer = null; }
  persistSessionNow();
  updateSyncedFingerprint();
  fullRefresh();
  renderLibrary();
  setIoStatus(`Opened "${entry.name}" from the library.`);
}

async function deleteModelFromLibrary(key, name) {
  if (!window.confirm(`Remove "${name}" from the library?\n\nThis only forgets it here — anything already on the radio stays.`)) return;
  try {
    await library.deleteEntry(key);
    deploySelection.delete(key);
    await refreshLibrary();
    setIoStatus(`Removed "${name}" from the library.`);
  } catch (e) {
    setIoStatus("Couldn't remove that model: " + errMessage(e), "warn");
  }
}

function newModelFromDefaults() {
  if (el.modelMenu) el.modelMenu.open = false;
  const name = window.prompt("Name for the new model (this is the name on the radio):", "");
  if (name === null) return;
  const check = library.validateModelName(name, new Set(libraryEntries.map((e) => e.key)));
  if (!check.ok) {
    setIoStatus(check.reason, "warn");
    return;
  }
  if (hasUnsyncedChanges() && !window.confirm("Replace the config in the editor with a fresh default?")) return;
  state.cfg = newDefault();
  state.trivia = undefined;
  state.model = name.trim();
  el.modelName.value = state.model;
  state.selectedId = null;
  if (autosaveTimer) { clearTimeout(autosaveTimer); autosaveTimer = null; }
  persistSessionNow();
  updateSyncedFingerprint();
  fullRefresh();
  renderModelChip();
  saveCurrentToLibrary({ silent: true });
}

if (el.deployScripts) el.deployScripts.addEventListener("change", updateDeployConfirmState);
if (el.btnModelNew) el.btnModelNew.addEventListener("click", newModelFromDefaults);
if (el.btnModelRename) el.btnModelRename.addEventListener("click", renameCurrentModel);
if (el.btnModelClear) {
  el.btnModelClear.addEventListener("click", async () => {
    if (libraryEntries.length === 0) {
      setIoStatus("The library is already empty.");
      return;
    }
    if (!window.confirm(`Remove all ${libraryEntries.length} model(s) from this computer's library?\n\nNothing already on the radio is touched.`)) return;
    try {
      for (const entry of [...libraryEntries]) await library.deleteEntry(entry.key);
      deploySelection.clear();
      await refreshLibrary();
      setIoStatus("Library cleared.");
    } catch (e) {
      setIoStatus("Couldn't clear the library: " + errMessage(e), "warn");
    }
  });
}

// ---------------------------------------------------------------------
// Top bar: Open / Save / Deploy / Download bundle (Task 3, file I/O +
// deploy + zip bundle). Every actual decision (parsing, filename/model-name
// rules, manifest building, zip bytes, permission re-request) lives in
// lib/fileio.mjs / lib/deploy.mjs / lib/zip.mjs / lib/images.mjs; this
// section is just event wiring + state mutation + user feedback
// (setIoStatus).
// ---------------------------------------------------------------------

function errMessage(e) {
  return e && e.message ? e.message : String(e);
}
function isAbort(e) {
  return !!(e && e.name === "AbortError");
}

// The Task 2 review finding this task fixes (see fileio.mjs's
// activeIsPageTitleInput() for the full rationale): blur a focused
// pages-panel title input BEFORE swapping in a newly opened cfg, so
// refreshPages()'s own "don't stomp active typing" skip doesn't leave that
// field showing stale text from the file that just got replaced.
function blurStalePageTitleInput() {
  if (fileio.activeIsPageTitleInput(pageRowEls, document.activeElement)) {
    document.activeElement.blur();
  }
}

// loadFromFile(file, handle) -- the one place Open's three entry points
// (showOpenFilePicker, the fallback <input type=file>, drag-drop onto the
// page) converge: `handle` is the FileSystemFileHandle when opened via the
// picker, null otherwise (fallback/drag-drop give only a File -- Save later
// downloads instead of writing in place, correctly, since there's no handle
// to write through).
async function loadFromFile(file, handle) {
  let text;
  try {
    text = await file.text();
  } catch (e) {
    setIoStatus("Couldn't read " + file.name + ": " + errMessage(e));
    return;
  }
  let parsed;
  try {
    parsed = parse(text);
  } catch (e) {
    setIoStatus("Couldn't parse " + file.name + ": " + errMessage(e));
    return;
  }

  // Fix-wave finding 3 (Important): migrate BEFORE validate (or anything
  // else) ever sees the opened cfg -- the same deserialize-then-migrate
  // order config.lua's own Config.load uses on the radio, every load,
  // unconditionally. Without this, a genuine pre-v2 file (kind="latched"
  // commands, old sounds/moves/moods/sliders page keys) always failed
  // validate() outright instead of being migrated the way the radio itself
  // migrates it -- see model.mjs's migrate() for the full port. Mutates
  // parsed.value in place (same convention as config.lua's own C.migrate).
  migrate(parsed.value);

  blurStalePageTitleInput();

  const loaded = fileio.buildOpenedState({ cfg: parsed.value, filename: file.name, previousModel: state.model });
  state.cfg = loaded.cfg;
  state.trivia = parsed.trivia;
  state.filename = loaded.filename;
  state.model = loaded.model;
  state.fileHandle = handle || null;
  state.dirty = false;
  state.selectedId = null;
  state.engaged = new Set();
  // The in-memory image store is session-scoped, not part of the .lua file
  // -- an opened file's own `image` references (if any) simply aren't in
  // the store yet; refreshImageWarning() surfaces that lenient warning
  // rather than this Open flow trying to guess/reconstruct image bytes it
  // was never given.
  state.images = new Map();
  state.drag = null;
  state.page = CANVAS_PAGES[0].key;

  // Session persistence (2026-08-05-droidix-session-persist), spec §4:
  // "Open-file still wins: opening a file replaces the session (and
  // updates the autosave)". The PREVIOUS session's persisted image blobs
  // need an explicit wipe here (best-effort, fire-and-forget): left behind,
  // a stale blob could otherwise resurface on some LATER boot if this newly
  // opened file happens to reference a same-named `image` that was never
  // actually re-uploaded this session (see clearImageBlobs()'s own
  // comment). The just-opened file IS the current on-disk truth, so the
  // beforeunload guard should stay quiet until the NEXT edit -- same as a
  // freshly booted defaults session (see state.syncedFingerprint's own
  // comment) -- rather than misleadingly warning about "unsaved changes"
  // for a file that was just read from disk, unmodified, a moment ago. Any
  // now-stale "Restored unsaved session" banner from an earlier boot is
  // hidden too -- it described a DIFFERENT cfg, no longer the one on screen.
  //
  // Review fix (Important, live-reproduced): the localStorage SNAPSHOT
  // itself must be replaced SYNCHRONOUSLY, right here -- not left to the
  // debounced scheduleAutosave() path fullRefresh()'s own refreshTopbar()
  // call below would otherwise trigger. Between updateSyncedFingerprint()
  // below and that debounce actually firing (session.mjs's own
  // AUTOSAVE_DEBOUNCE_MS, 300ms), the fingerprint already matches the NEW
  // cfg (so the beforeunload guard goes quiet) while localStorage still
  // holds the OLD, pre-Open session -- a refresh/crash in that window
  // restores the STALE session on next boot, with no guard to have warned
  // about it (the one thing that's supposed to catch "about to lose
  // something" already thinks everything's synced). Cancelling any pending
  // timer first (rather than just calling persistSessionNow() and leaving
  // the old timer to redundantly re-fire later) mirrors discardSession()'s
  // own "immediate, decisive, no dangling async" pattern for the same class
  // of state transition.
  if (autosaveTimer !== null) {
    clearTimeout(autosaveTimer);
    autosaveTimer = null;
  }
  persistSessionNow();
  clearImageBlobs().catch(() => {});
  updateSyncedFingerprint();
  el.sessionBanner.hidden = true;

  el.modelName.value = state.model;
  syncPropertyPanel();
  refreshSettingsForm(); // re-point every settings field at the newly opened cfg -- see that function's own comment
  fullRefresh();
  setIoStatus("Opened " + file.name + ".");
}

async function openFlow() {
  if (fileio.hasOpenPicker()) {
    try {
      const { file, handle } = await fileio.pickOpenFile();
      await loadFromFile(file, handle);
    } catch (e) {
      if (isAbort(e)) return; // user canceled the picker -- silent no-op
      setIoStatus("Open failed: " + errMessage(e));
    }
  } else {
    el.fileInput.click();
  }
}

el.btnOpen.addEventListener("click", openFlow);

el.fileInput.addEventListener("change", () => {
  const file = el.fileInput.files && el.fileInput.files[0];
  el.fileInput.value = ""; // allow re-selecting the same filename later
  if (file) loadFromFile(file, null);
});

// Drag-drop a .lua file anywhere onto the page (brief: "drag-drop onto the
// page") -- no other element in this app accepts an HTML5 drag, so a
// window-level listener is safe (canvas drag/resize is pointer-event based,
// a different mechanism entirely).
window.addEventListener("dragover", (e) => {
  e.preventDefault();
});
window.addEventListener("drop", (e) => {
  e.preventDefault();
  const file = e.dataTransfer && e.dataTransfer.files && e.dataTransfer.files[0];
  if (file) loadFromFile(file, null);
});

el.modelName.addEventListener("input", () => {
  state.model = el.modelName.value;
  // Not markDirty(): the model name only affects WHERE a save/deploy writes
  // to (filename/entry name), not the cfg content itself.
  refreshTopbar();
});

// Trustworthy deploy (2026-08-05-droidix-deploy-trust), spec §5: Save's
// silent download fallback used to read as "saved to the sim" -- a user
// with no active in-place file handle (or a lost/denied write permission,
// or a write that failed) would see "Downloaded cfg_x.lua." and reasonably
// (but wrongly) assume that meant the sim's own on-disk file was updated,
// the same way an in-place Save's "Saved to cfg_x.lua." message does.
// `fallbackReason`, when set, is folded into ONE final message (rather than
// the old code's own intermediate "...downloading instead." status line,
// which the download branch below always immediately overwrote anyway,
// silently discarding whatever reason it just gave) so the user sees the
// WHY and the loud "did NOT update the sim" warning together, in the one
// status line that actually survives.
async function saveFlow() {
  const text = serialize(state.cfg, state.trivia);
  let fallbackReason = null;

  if (state.fileHandle) {
    const granted = await fileio.ensureReadWritePermission(state.fileHandle);
    if (granted) {
      try {
        await fileio.writeToHandle(state.fileHandle, text);
        state.dirty = false;
        refreshTopbar();
        setIoStatus("Saved to " + state.filename + ".");
        refreshImageWarning();
        updateSyncedFingerprint(); // spec §3: Save clears the beforeunload guard
        return;
      } catch (e) {
        fallbackReason = "Save failed (" + errMessage(e) + ")";
      }
    } else {
      fallbackReason = "Write permission not granted";
    }
  }

  const name = fileio.cfgFilename(state.model);
  fileio.downloadText(name, text);
  state.filename = name;
  state.dirty = false;
  refreshTopbar();
  const prefix = fallbackReason ? `${fallbackReason}. ` : "";
  setIoStatus(
    `${prefix}Downloaded ${name} to your browser's download folder — this did NOT update the sim. Use Deploy to update the sim.`,
    "warn"
  );
  refreshImageWarning();
  updateSyncedFingerprint(); // spec §3: Save (fallback download) clears the beforeunload guard
}

el.btnSave.addEventListener("click", saveFlow);

// ---------------------------------------------------------------------
// Deploy confirmation dialog (trustworthy deploy,
// 2026-08-05-droidix-deploy-trust). User-reported: deploys silently landed
// in wrong places/filenames -- one click, no review, no folder
// normalization, a Save fallback that read as success. This section is the
// UI glue ONLY: every actual decision (folder kind, base path prefix, file
// plan text, existing-cfg mismatch) is lib/deployplan.mjs's own pure logic
// (node-tested); every actual handle/manifest/write/verify step is
// lib/deploy.mjs's own two-phase prepareDeployPlan()/writeDeployPlan() (see
// that file's own header comment for why Deploy is now inherently
// two-phase, not one-shot). Deploy… and the "target: <name>" link both now
// funnel through the SAME openDeployDialog() -- spec §1: "ALWAYS shown
// before writing" applies to both entry points, not just the primary
// button.
// ---------------------------------------------------------------------

// targetLabelEpoch -- root-cause fix (2026-08-05-droidix-deploy-trust) for
// a user report that read as "the persisted target handle survived a
// re-pick": deploy.mjs's own getTargetHandle()/idbSetHandle() storage seam
// is provably correct (test_deploy_logic.mjs's own dedicated seam test) --
// the REAL bug was here: boot's own fire-and-forget
// `deploy.peekStoredTarget().then(...)` (below, in the Boot section) could
// resolve AFTER a user's own fresh re-pick already updated the "target:
// <name>" label, silently overwriting it back to the STALE pre-re-pick
// name -- so the picker/storage genuinely worked, but the label lied about
// it. Every REAL target-determining action (setDeployTargetLabel(), never
// the raw updateDeployTargetLabel()) bumps this epoch FIRST; the boot-time
// peek captures its own epoch snapshot before its async read starts and
// discards its result if the epoch has since moved on -- the classic
// "stale read loses to a newer write" guard.
let targetLabelEpoch = 0;

function updateDeployTargetLabel(name) {
  el.btnDeployTarget.textContent = name ? `Radio folder: ${name}` : "Radio folder: none chosen";
}
function setDeployTargetLabel(name) {
  targetLabelEpoch++;
  updateDeployTargetLabel(name);
}

// storeImagesForBundle() -- the {filename, bytes} list deploy.mjs's own
// buildBundleEntries(..., images) param expects: only images this session's
// store ACTUALLY has bytes for (a command whose `image` names a filename
// never uploaded this session contributes nothing here -- that's exactly
// the lenient "missing/unloadable image -> fallback" case, refreshImageWarning()
// already surfaces it, and Deploy/Download simply ship without it rather
// than erroring the whole bundle).
function storeImagesForBundle() {
  return Array.from(state.images, ([filename, entry]) => ({ filename, bytes: entry.bytes }));
}

// deployDialogState -- the plan the confirm dialog is currently showing
// (deploy.mjs's own prepareDeployPlan() return shape), or null when the
// dialog is closed. Read fresh at "Deploy" click time by confirmDeploy()
// (never cached separately), so a "use this name" click's own Model-field
// change is guaranteed to be reflected in
// what actually gets written.
let deployDialogState = null;

function showDeployModal() {
  el.deployModalOverlay.hidden = false;
}
function hideDeployModal() {
  el.deployModalOverlay.hidden = true;
}

// renderDeployModal() -- fills the dialog's own DOM from deployDialogState
// + the CURRENT state.model (re-read every call, not cached on
// deployDialogState itself, so a "use this name" click's own field change
// is reflected immediately without a second prepareDeployPlan() round
// trip -- only the target/folder-kind side needs a fresh handle read,
// never the model name).
function renderDeployModal() {
  const { targetHandle, targetPickedAt, manifest, folderKind, existingCfgNames } = deployDialogState;
  const basePrefix = deployplan.basePrefixForFolderKind(folderKind);
  const cfgName = fileio.cfgFilename(state.model);
  const images = storeImagesForBundle();
  const filePlan = deployplan.buildFilePlan({ basePrefix, fileCount: manifest.length, imageCount: images.length, cfgFilename: cfgName });

  renderDeployWhat();

  // Name the KIND of destination first ("the simulator — scripts"), since
  // that is the thing being decided; the folder is the evidence for it.
  const destKind = deployplan.destinationKind(deployDialogState.targetPathHint || targetHandle.name);
  el.deployModalTarget.textContent =
    deployplan.destinationLabel(destKind, deployplan.targetPathLabel(targetHandle.name, targetPickedAt, Date.now()));
  el.deployModalNote.textContent = deployplan.folderKindNote(folderKind, targetHandle.name);

  el.deployModalPlan.innerHTML = "";
  if (el.deployFileList) el.deployFileList.innerHTML = "";
  // Field fix #2 (2026-08-05): name the SOURCE folder too -- a wrong stored
  // source (e.g. a scripts-level parent, or some unrelated folder) was
  // previously invisible in this dialog, which only ever described the
  // target side.
  const sourceLine = `from source: ${deployDialogState.sourceName} — ${manifest.length} file${manifest.length === 1 ? "" : "s"}`;
  // Paths and counts are troubleshooting detail, not a decision -- they go
  // behind "Exact files" so the dialog reads as: where it's going, what's
  // going, anything you must know. Warnings stay out here, always visible.
  for (const line of [sourceLine, filePlan.filesLine, filePlan.cfgLine]) {
    const div = document.createElement("div");
    div.className = "plan-line";
    div.textContent = line;
    (el.deployFileList || el.deployModalPlan).appendChild(div);
  }
  // Field fix (2026-08-05): a polluted SOURCE tree (nested droidix/ bundle
  // or stray cfg_*.lua, both leftovers of the pre-normalization deploy bug)
  // is sanitized out of the manifest at plan time -- say so instead of
  // silently showing a smaller count than the folder holds.
  const dropped = deployDialogState.droppedSourcePaths || [];
  if (dropped.length > 0) {
    const div = document.createElement("div");
    div.className = "plan-line skip-note";
    div.textContent = `skipped ${dropped.length} stray source file${dropped.length === 1 ? "" : "s"} (nested droidix/ or cfg_*.lua — never shipped)`;
    (el.deployFileList || el.deployModalPlan).appendChild(div);
  }
  // Field fix (2026-08-05): a droidix/ folder nested INSIDE the deploy's
  // droidix-level folder is the old bug's leftover -- warn loudly right in
  // the plan, since a stale target handle pointing at such a nest is
  // otherwise indistinguishable from the real folder (same leaf name).
  if (deployDialogState.nestedDroidix) {
    const div = document.createElement("div");
    div.className = "plan-line nest-warn";
    div.textContent = deployplan.nestedDroidixNote(targetHandle.name);
    el.deployModalPlan.appendChild(div);
  }
  // Field fix #2 (2026-08-05): an unusable source (no marker files left
  // after sanitization -- e.g. an unrelated folder was granted as source)
  // BLOCKS Deploy outright; shipping a cfg with zero-or-partial scripts is
  // never what the user meant. "Change source…" is the way out.
  if (deployDialogState.sourceUnusable) {
    const div = document.createElement("div");
    div.className = "plan-line nest-warn";
    div.textContent = deployplan.sourceUnusableNote(deployDialogState.sourceName);
    el.deployModalPlan.appendChild(div);
  }
  // Field-diagnosed 2026-08-05 (file birth-time forensics): FrSky Suite
  // snapshots the whole sim persist tree into memory at launch and writes
  // dirty files back over the disk when it EXITS -- a deploy made while
  // the Suite is open lands on disk and is then silently bulldozed at
  // Suite quit, which reads exactly like "deploy did nothing". A web page
  // cannot see processes, so this is a permanent, unconditional reminder
  // in the one place every deploy passes through.
  // The Suite only clobbers writes to its OWN storage, so this warning
  // belongs on a simulator destination -- shown on "unknown" too, since a
  // wrong silence there is worse than a redundant reminder.
  if (destKind !== "radio") {
    const suiteWarn = document.createElement("div");
    suiteWarn.className = "plan-line nest-warn";
    suiteWarn.textContent = destKind === "simulator"
      ? "Quit the FrSky Suite app first (Cmd+Q, not just the window). If it's running it will overwrite this update when it closes — relaunch it once you see “Radio updated”."
      : "If this is a simulator folder, quit the FrSky Suite app first (Cmd+Q) — a running Suite overwrites the update when it closes.";
    el.deployModalPlan.appendChild(suiteWarn);
  }
  el.deployModalConfirm.disabled = !!deployDialogState.sourceUnusable;

  // What ELSE is already on the radio (2026-08-05 simplification): with a
  // model library, "these filenames don't match the Model field" was a
  // question from the old one-config-at-a-time world -- it listed files
  // with adopt-this-name links that only made sense when the tool could
  // hold a single config. Now the models being written are ticked above,
  // so all this needs to say is that other people's models on the radio
  // are left alone. One quiet line, nothing to decide.
  const cfgNamesBeingWritten = new Set(
    (libraryEntries.length > 0
      ? library.cfgEntriesFor(libraryEntries, deploySelection, serialize)
      : [{ filename: fileio.cfgFilename(state.model) }]).map((e) => e.filename)
  );
  const untouched = (existingCfgNames || []).filter((n) => !cfgNamesBeingWritten.has(n));
  el.deployModalExistingLabel.textContent = untouched.length === 0
    ? ""
    : `${untouched.length} other model config(s) already there — left untouched.`;
}


// renderDeployWhat() -- the update dialog's "what gets sent" controls: the
// program toggle (labelled with the REAL source-vs-radio comparison, so
// "nothing changed" is visible before writing) and one checkbox per saved
// model. The safety rules live here: skipping the program is only offered
// when every file already matches, and Update is refused when nothing at
// all is selected.
function renderDeployWhat() {
  if (!el.deployScripts) return;
  const plan = deployDialogState;
  const diff = plan && plan.scriptDiff;
  const count = plan ? plan.manifest.length : 0;

  if (!diff) {
    el.deployScriptsLabel.textContent = `Droidix program — ${count} files (couldn't check the radio; sending all)`;
    el.deployScripts.checked = true;
    el.deployScripts.disabled = true;
  } else if (diff.changed === 0) {
    el.deployScriptsLabel.textContent = `Droidix program — already up to date (${count} files)`;
    el.deployScripts.disabled = false;
  } else {
    el.deployScriptsLabel.textContent = `Droidix program — ${diff.changed} file(s) need updating`;
    el.deployScripts.checked = true;
    el.deployScripts.disabled = true;
  }

  const existing = new Set(plan ? plan.existingCfgNames || [] : []);
  el.deployModels.innerHTML = "";
  if (libraryEntries.length === 0) {
    const hint = document.createElement("div");
    hint.className = "hint-text";
    hint.textContent = "No saved models — the console on screen will be copied instead.";
    el.deployModels.appendChild(hint);
  } else {
    const nowMs = Date.now();
    for (const entry of libraryEntries) {
      const summary = library.entrySummary(entry, nowMs);
      const row = document.createElement("label");
      row.className = "model-row";
      const cb = document.createElement("input");
      cb.type = "checkbox";
      cb.checked = deploySelection.has(entry.key);
      cb.addEventListener("change", () => {
        if (cb.checked) deploySelection.add(entry.key);
        else deploySelection.delete(entry.key);
        updateDeployConfirmState();
      });
      row.appendChild(cb);
      const name = document.createElement("span");
      name.className = "model-name";
      name.textContent = summary.name;
      row.appendChild(name);
      const meta = document.createElement("span");
      meta.className = "model-meta";
      meta.textContent = `${summary.buttons} buttons · ` +
        (existing.has(summary.filename) ? "replaces the copy there" : "new on the radio");
      row.appendChild(meta);
      el.deployModels.appendChild(row);
    }
  }
  updateDeployConfirmState();
}

// Update is only clickable when it would actually do something, and never
// when the program folder can't supply the files.
function updateDeployConfirmState() {
  if (!el.deployModalConfirm) return;
  const unusable = !!(deployDialogState && deployDialogState.sourceUnusable);
  const writingScripts = el.deployScripts && el.deployScripts.checked;
  const writingConfigs = libraryEntries.length === 0 || deploySelection.size > 0;
  el.deployModalConfirm.disabled = unusable || (!writingScripts && !writingConfigs);
}

// openDeployDialog(forcePickTarget) -- the ONE entry point both "Deploy…"
// (forcePickTarget: false -- reuse the remembered target if one exists) and
// the "target: <name>" link (forcePickTarget: true -- always re-prompt)
// call. Resolves handles + reads enough to build a plan (deploy.mjs's own
// prepareDeployPlan() -- writes nothing), then shows the confirm dialog.
// Never writes -- see confirmDeploy() for the actual write, which only
// happens after an explicit "Deploy" click INSIDE the dialog (spec §1:
// "ALWAYS shown before writing").
// Review fix (minor): both trigger buttons are disabled for the DURATION of
// prepareDeployPlan() -- a double-click (either the same button twice, or
// one then the other, before the first call resolves) used to be able to
// race two concurrent prepareDeployPlan() calls against the same
// deployDialogState/DOM, with no guarantee the LAST one to resolve is the
// one that actually corresponds to the dialog's own visible content by
// then. Disabling closes that window the cheap way -- there's simply
// nothing left to double-click.
async function openDeployDialog(forcePickTarget) {
  if (!deploySupported) {
    setIoStatus("Deploy needs a Chromium browser (File System Access API) -- use Download bundle instead.");
    return;
  }
  el.btnDeploy.disabled = true;
  el.btnDeployTarget.disabled = true;
  try {
    setIoStatus("Preparing deploy…");
    deployDialogState = await deploy.prepareDeployPlan({ forcePickTarget });
    setDeployTargetLabel(deployDialogState.targetHandle.name);
    setIoStatus("");
    renderDeployModal();
    showDeployModal();
  } catch (e) {
    deployDialogState = null;
    if (isAbort(e)) {
      setIoStatus("Deploy canceled.");
      return;
    }
    setIoStatus("Couldn't prepare deploy: " + errMessage(e), "warn");
  } finally {
    // Re-applies the cfg-validity gate too (applyExportGate's own
    // disabled state, last set by refreshStatus()) rather than just
    // unconditionally re-enabling -- an invalid cfg must stay gated even
    // after this dialog attempt finishes, same as before this fix existed.
    applyExportGate(validate(state.cfg).ok);
  }
}

el.btnDeploy.addEventListener("click", () => openDeployDialog(false));
el.btnDeployTarget.addEventListener("click", () => openDeployDialog(true));

// "Change folder…" (inside the open dialog) -- always force-re-picks (same
// picker semantics as the "target: <name>" link outside it), then
// refreshes the SAME open dialog in place with the new folder's own plan --
// never closes/reopens, so Cancel/Deploy stay one click away throughout.
// Review fix (minor): same double-trigger race as openDeployDialog()'s own
// fix above, scoped to this button's own prepareDeployPlan() call --
// disabled for its duration (Deploy is disabled alongside it, not just
// Change folder… itself, so a click can't confirm a plan that's mid-
// refresh); Cancel stays enabled throughout so the user can always bail
// out immediately regardless of an in-flight folder change.
el.deployModalChange.addEventListener("click", async () => {
  el.deployModalChange.disabled = true;
  el.deployModalSource.disabled = true;
  el.deployModalConfirm.disabled = true;
  try {
    setIoStatus("Requesting a different folder…");
    deployDialogState = await deploy.prepareDeployPlan({ forcePickTarget: true });
    setDeployTargetLabel(deployDialogState.targetHandle.name);
    setIoStatus("");
    renderDeployModal();
  } catch (e) {
    if (isAbort(e)) {
      setIoStatus("Folder change canceled.");
      return;
    }
    setIoStatus("Couldn't change folder: " + errMessage(e), "warn");
  } finally {
    el.deployModalChange.disabled = false;
    el.deployModalSource.disabled = false;
    // Not unconditionally re-enabled: renderDeployModal() gates Deploy on
    // sourceUnusable, and this finally must never override that gate.
    el.deployModalConfirm.disabled = !!(deployDialogState && deployDialogState.sourceUnusable);
  }
});

// "Change source…" (field fix #2, 2026-08-05) -- same in-place-refresh
// contract as Change folder…, but force-re-picks the SOURCE side
// (deploy.mjs's getSourceHandle({forcePick:true}) via prepareDeployPlan's
// own forcePickSource) -- the escape hatch for a wrong granted source
// (which used to be un-fixable from the UI entirely: no control ever
// re-prompted the source picker once a handle was stored).
el.deployModalSource.addEventListener("click", async () => {
  el.deployModalChange.disabled = true;
  el.deployModalSource.disabled = true;
  el.deployModalConfirm.disabled = true;
  try {
    setIoStatus("Requesting a different source folder…");
    deployDialogState = await deploy.prepareDeployPlan({ forcePickSource: true });
    setDeployTargetLabel(deployDialogState.targetHandle.name);
    setIoStatus("");
    renderDeployModal();
  } catch (e) {
    if (isAbort(e)) {
      setIoStatus("Source change canceled.");
      return;
    }
    setIoStatus("Couldn't change source: " + errMessage(e), "warn");
  } finally {
    el.deployModalChange.disabled = false;
    el.deployModalSource.disabled = false;
    el.deployModalConfirm.disabled = !!(deployDialogState && deployDialogState.sourceUnusable);
  }
});

el.deployModalCancel.addEventListener("click", () => {
  hideDeployModal();
  deployDialogState = null;
  setIoStatus("Deploy canceled.");
});

// confirmDeploy() -- the ACTUAL write, spec §4's own "verified writes":
// deploy.mjs's writeDeployPlan() writes every entry then reads the cfg
// entry back and byte-compares it, throwing (rather than a silently-wrong
// "success") on any mismatch -- the catch branch below is the ONE place
// EITHER a write failure OR a verification failure surfaces, with
// writeDeployPlan()'s own error message already naming what to check.
async function confirmDeploy() {
  if (!deployDialogState) return;
  if (deployDialogState.sourceUnusable) return; // belt to renderDeployModal()'s disabled-button braces
  const plan = deployDialogState;
  hideDeployModal();
  let lastProgress = null;
  try {
    // Multi-model deploy (2026-08-05): the library's ticked entries become
    // one cfg write each. With an empty library this stays exactly the old
    // single-config behaviour (cfgEntries undefined -> the in-editor cfg).
    const cfgEntries = libraryEntries.length > 0
      ? library.cfgEntriesFor(libraryEntries, deploySelection, serialize)
      : null;
    const skipScripts = !!(el.deployScripts && !el.deployScripts.checked);
    const result = await deploy.writeDeployPlan(plan, state.model, state.cfg, state.trivia, storeImagesForBundle(), (done, total, path) => {
      lastProgress = { done, total };
      setIoStatus(`Deploying… ${done}/${total} (${path})`);
    }, { cfgEntries, skipScripts });
    setDeployTargetLabel(result.targetName);
    const cfgCount = (result.cfgPaths || [result.cfgPath]).length;
    const scriptsPart = skipScripts ? "program already up to date" : `program updated (${result.scriptsWritten} files)`;
    setIoStatus(`Radio updated — ${scriptsPart}, ${cfgCount} model(s) copied and checked.`);
    updateSyncedFingerprint(); // spec §3: Deploy clears the beforeunload guard
  } catch (e) {
    const prefix = lastProgress ? `Deploy failed after ${lastProgress.done}/${lastProgress.total}: ` : "Deploy failed: ";
    setIoStatus(prefix + errMessage(e), "warn");
  } finally {
    deployDialogState = null;
  }
}
el.deployModalConfirm.addEventListener("click", confirmDeploy);

// pickFolderFiles() -- Promise wrapper around the hidden webkitdirectory
// <input>, Download bundle's own source-reading fallback for a browser
// without showDirectoryPicker (deploy.mjs's manifestFromFileList() consumes
// its result).
function pickFolderFiles() {
  return new Promise((resolve, reject) => {
    const input = el.dirInput;
    const onChange = () => {
      input.removeEventListener("change", onChange);
      const files = Array.from(input.files || []);
      input.value = "";
      if (files.length === 0) reject(Object.assign(new Error("No folder selected."), { name: "AbortError" }));
      else resolve(files);
    };
    input.addEventListener("change", onChange, { once: true });
    input.click();
  });
}

async function downloadBundle() {
  try {
    setIoStatus("Reading scripts/droidix…");
    const manifest = deploySupported
      ? await deploy.buildManifest(await deploy.getSourceHandle())
      : await deploy.manifestFromFileList(await pickFolderFiles());
    const entries = deploy.buildBundleEntries(manifest, state.model, state.cfg, state.trivia, storeImagesForBundle());
    const bytes = zip.buildZip(entries);
    fileio.downloadBytes("droidix-bundle.zip", bytes, "application/zip");
    setIoStatus(`Downloaded droidix-bundle.zip (${entries.length} file(s)).`);
    updateSyncedFingerprint(); // spec §3: Download bundle clears the beforeunload guard
  } catch (e) {
    if (isAbort(e)) {
      setIoStatus("Download bundle canceled.");
      return;
    }
    setIoStatus("Download bundle failed: " + errMessage(e));
  }
}

el.btnDownload.addEventListener("click", downloadBundle);

// ---------------------------------------------------------------------
// Boot
// ---------------------------------------------------------------------
// Session persistence (2026-08-05-droidix-session-persist), spec §2:
// restore an autosaved session INSTEAD OF newDefault(), if one exists --
// must run before wireSettingsForm() (its own bind* helpers read
// state.cfg's CURRENT values at bind time -- see that function's own Task 3
// review-finding comment on why they read `state.cfg` live in the first
// place) and before this section's own first fullRefresh() call.
const restoredSession = restoreSessionFromStorage();
if (restoredSession) {
  state.cfg = restoredSession.cfg;
  state.trivia = restoredSession.trivia;
  state.model = restoredSession.model;
  state.dirty = true; // unsaved relative to any real file/deploy target -- see state.syncedFingerprint's own comment
  showSessionBanner(restoredSession.savedAt);
} else {
  // Fresh-defaults boot (never autosaved anything yet, or storage was
  // unreadable/corrupt): nothing is at risk, so the beforeunload guard
  // should stay quiet until the user actually changes something -- see
  // state.syncedFingerprint's own comment on this restored-vs-defaults
  // asymmetry.
  updateSyncedFingerprint();
}
restoreImagesFromDb(); // async, not awaited -- see that function's own comment

buildPagesList();
buildErrorLabelsList();
wireSettingsForm();
syncPropertyPanel();
el.modelName.value = state.model;
if (!deploySupported) {
  el.browserNote.hidden = false;
  el.browserNote.textContent =
    "This browser doesn't support the File System Access API: Open still works via a file picker/drag-drop, " +
    "Save downloads a file instead of writing in place, Deploy is unavailable (use Download bundle, which " +
    "falls back to a folder picker), and Download bundle builds its zip from that folder-picker fallback.";
  el.btnDeploy.title = "Requires a Chromium browser (Chrome/Edge) -- File System Access API";
}
// Best-effort prefill of the "change target" label from whatever target was
// last used, without touching permissions (no prompt) -- silently does
// nothing if unsupported/unavailable. Epoch-guarded (see targetLabelEpoch's
// own comment, trustworthy deploy 2026-08-05-droidix-deploy-trust): this
// async read can resolve at ANY point after boot -- if a real deploy or a
// "Change folder…" already happened by the time it does, its OWN result is
// stale and must be discarded, not applied on top of a newer, already-
// correct label.
const bootTargetLabelEpoch = targetLabelEpoch;
if (deploySupported) {
  deploy
    .peekStoredTarget()
    .then((info) => {
      if (targetLabelEpoch !== bootTargetLabelEpoch) return; // stale -- a real target change already happened
      updateDeployTargetLabel(info ? info.name : null);
    })
    .catch(() => {});
} else {
  updateDeployTargetLabel(null);
}
fullRefresh();

// Model library (2026-08-05): populate the panel at boot. Best-effort --
// IndexedDB being unavailable leaves an empty list and the single-config
// deploy path, never a broken page.
refreshLibrary().catch(() => {});
