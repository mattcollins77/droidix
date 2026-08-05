// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Host test for lib/deployplan.mjs's pure exports (trustworthy deploy,
// 2026-08-05-droidix-deploy-trust). See that file's own header comment --
// no FileSystemDirectoryHandle/window/indexedDB access anywhere in it, so
// every decision the new confirm-before-writing Deploy flow makes (folder
// kind, base path prefix, existing-cfg mismatch, file-plan text, target
// identity label) is testable here as plain functions of plain data,
// exactly like editor.mjs/model.mjs/session.mjs. The INTEGRATION-level
// exercise of these same decisions against fake directory handles (the 4
// scenarios spec §7 explicitly calls for -- droidix-folder/scripts-folder/
// empty target, existing-cfg-mismatch) lives in test_deploy_logic.mjs
// instead (prepareDeployPlan()/writeDeployPlan(), which call this module's
// own exports internally) -- this file only ever needs plain {name, kind}
// arrays, never a real/faked handle at all.
import { createHarness } from "./helper.mjs";
import { cfgFilename } from "../lib/fileio.mjs";
import {
  detectFolderKind,
  basePrefixForFolderKind,
  folderKindNote,
  findExistingCfgFiles,
  buildExistingCfgReport,
  modelNameForExistingCfg,
  buildFilePlan,
  targetPathLabel,
  hasDroidixDirChild,
  nestedDroidixNote,
  sourceUnusableNote,
} from "../lib/deployplan.mjs";

const t = createHarness();

// ---- detectFolderKind ------------------------------------------------
t.eq(
  detectFolderKind([
    { name: "main.lua", kind: "file" },
    { name: "commands.lua", kind: "file" },
    { name: "ui", kind: "directory" },
  ]),
  "droidix-folder",
  "both marker files present at the top level -> droidix-folder, regardless of what else is there"
);
t.eq(
  detectFolderKind([{ name: "main.lua", kind: "file" }]),
  "other",
  "only ONE marker file present -> not enough to call it a droidix folder (falls to 'other', no droidix/ child either)"
);
t.eq(
  detectFolderKind([{ name: "droidix", kind: "directory" }]),
  "scripts-folder",
  "no marker files at this level, but a droidix/ subdirectory exists -> scripts-folder"
);
t.eq(
  detectFolderKind([
    { name: "main.lua", kind: "file" },
    { name: "commands.lua", kind: "file" },
    { name: "droidix", kind: "directory" },
  ]),
  "droidix-folder",
  "droidix-folder takes priority even if (unusually) a droidix/ child ALSO exists alongside the marker files"
);
t.eq(detectFolderKind([]), "other", "an empty listing -> other");
t.eq(detectFolderKind([{ name: "readme.txt", kind: "file" }]), "other", "unrelated contents -> other");
t.eq(
  detectFolderKind([
    { name: "main.lua", kind: "directory" }, // a DIRECTORY named main.lua, not a file
    { name: "commands.lua", kind: "file" },
  ]),
  "other",
  "a marker 'file' that's actually a directory doesn't count -- kind is checked, not just the name"
);
t.deepEq(detectFolderKind(null), "other", "a non-array input never throws, falls back to 'other'");
t.deepEq(detectFolderKind(undefined), "other", "undefined input never throws, falls back to 'other'");

// ---- basePrefixForFolderKind -------------------------------------------
t.eq(basePrefixForFolderKind("droidix-folder"), "", "droidix-folder -> empty prefix (write directly into the picked folder)");
t.eq(basePrefixForFolderKind("scripts-folder"), "droidix", "scripts-folder -> standard droidix/ prefix");
t.eq(basePrefixForFolderKind("other"), "droidix", "other -> standard droidix/ prefix too (the only other reasonable choice)");

// ---- folderKindNote -----------------------------------------------------
t.ok(folderKindNote("droidix-folder", "my-scripts-droidix").includes("already IS a droidix folder"), "droidix-folder note explains the folder already IS one");
t.ok(folderKindNote("droidix-folder", "my-scripts-droidix").includes("my-scripts-droidix"), "droidix-folder note names the folder");
t.ok(folderKindNote("droidix-folder", "x").includes("no droidix/ subfolder"), "droidix-folder note says explicitly no subfolder is nested");
t.ok(folderKindNote("scripts-folder", "scripts").includes("scripts/droidix/"), "scripts-folder note spells out the exact standard-layout path");
t.ok(folderKindNote("other", "empty-dir").includes("doesn't look like"), "other note is explicit that the folder is unrecognized");
t.ok(folderKindNote("other", "empty-dir").includes("empty-dir/droidix/"), "other note still spells out where the standard layout will land");
t.ok(folderKindNote("droidix-folder", null).length > 0, "a missing/null target name never throws -- falls back to a placeholder");

// ---- findExistingCfgFiles ------------------------------------------------
t.deepEq(
  findExistingCfgFiles([
    { name: "cfg_x20rs.lua", kind: "file" },
    { name: "cfg_bdx_bin.lua", kind: "file" },
    { name: "main.lua", kind: "file" },
    { name: "images", kind: "directory" },
  ]),
  ["cfg_bdx_bin.lua", "cfg_x20rs.lua"],
  "finds every cfg_*.lua file (case-insensitive convention, same regex as deploy.mjs's own buildBundleEntries collision guard), sorted, ignores non-matching files/directories"
);
t.deepEq(findExistingCfgFiles([{ name: "cfg_x.lua", kind: "directory" }]), [], "a DIRECTORY named cfg_x.lua doesn't count -- kind is checked");
t.deepEq(findExistingCfgFiles([]), [], "empty listing -> empty result");
t.deepEq(findExistingCfgFiles(null), [], "non-array input never throws");

// ---- buildExistingCfgReport ----------------------------------------------
{
  const report = buildExistingCfgReport(["cfg_oldmodel.lua"], "cfg_newmodel.lua");
  t.deepEq(report.names, ["cfg_oldmodel.lua"], "report.names carries every existing name through unchanged");
  t.deepEq(report.mismatches, ["cfg_oldmodel.lua"], "a name different from the current cfgFilename is a mismatch");
}
{
  const report = buildExistingCfgReport(["cfg_current.lua"], "cfg_current.lua");
  t.deepEq(report.mismatches, [], "a name that MATCHES the current cfgFilename is not a mismatch");
}
{
  const report = buildExistingCfgReport(["cfg_a.lua", "cfg_b.lua", "cfg_current.lua"], "cfg_current.lua");
  t.deepEq(report.mismatches, ["cfg_a.lua", "cfg_b.lua"], "multiple existing names: every one that differs is its own mismatch entry, the matching one excluded");
}
{
  const report = buildExistingCfgReport([], "cfg_current.lua");
  t.deepEq(report.names, [], "no existing files -> empty names");
  t.deepEq(report.mismatches, [], "...and empty mismatches, never a false-positive warning");
}
{
  const original = ["cfg_a.lua"];
  const report = buildExistingCfgReport(original, "cfg_b.lua");
  report.names.push("mutated");
  t.deepEq(original, ["cfg_a.lua"], "buildExistingCfgReport never mutates its input array (own copy returned)");
}

// ---- modelNameForExistingCfg ---------------------------------------------
t.eq(modelNameForExistingCfg("cfg_bdx_bin.lua"), "bdx_bin", "derives the model name from a cfg_<model>.lua filename (reuses fileio.mjs's own deriveModelFromFilename -- same rule Open's own model-name prefill uses)");
t.eq(modelNameForExistingCfg("not-a-cfg-file.lua"), null, "a name that doesn't match the convention returns null, never throws or guesses");
// Round-trip against fileio.mjs's own cfgFilename(), the write side --
// proves this module's "use that name" link and Open's own prefill agree.
for (const m of ["x20rs", "bdx_bin", "default"]) {
  t.eq(modelNameForExistingCfg(cfgFilename(m)), m, `round-trips against fileio.cfgFilename("${m}")`);
}

// ---- buildFilePlan --------------------------------------------------------
{
  const plan = buildFilePlan({ basePrefix: "droidix", fileCount: 42, imageCount: 3, cfgFilename: "cfg_bdx_bin.lua" });
  t.eq(plan.filesLine, "droidix/ — 42 files + 3 images", "the exact spec §1 example format, standard layout");
  t.eq(plan.cfgLine, "droidix/cfg_bdx_bin.lua", "cfg line carries the droidix/ prefix too");
}
{
  const plan = buildFilePlan({ basePrefix: "", fileCount: 12, imageCount: 0, cfgFilename: "cfg_m.lua" });
  t.eq(plan.filesLine, "(this folder) — 12 files", "empty basePrefix (droidix-folder target): no droidix/ label, and 0 images omits the '+ N images' clause entirely");
  t.eq(plan.cfgLine, "cfg_m.lua", "cfg line has no prefix either -- writes directly into the picked folder");
}
{
  const plan = buildFilePlan({ basePrefix: "droidix", fileCount: 1, imageCount: 1, cfgFilename: "cfg_m.lua" });
  t.eq(plan.filesLine, "droidix/ — 1 file + 1 image", "singular 'file'/'image' for a count of exactly 1");
}
{
  const plan = buildFilePlan({ basePrefix: "droidix", fileCount: 2, imageCount: 2, cfgFilename: "cfg_m.lua" });
  t.eq(plan.filesLine, "droidix/ — 2 files + 2 images", "plural for a count of 2");
}
{
  const plan = buildFilePlan({ basePrefix: "droidix", fileCount: 0, imageCount: 0, cfgFilename: "cfg_m.lua" });
  t.eq(plan.filesLine, "droidix/ — 0 files", "a zero file count still renders sanely (plural 'files', no images clause), never crashes");
}

// ---- targetPathLabel -------------------------------------------------
t.eq(targetPathLabel("scripts", null, 1000), "scripts", "no pickedAt known (legacy stored handle) -> just the bare name, no parenthetical");
t.eq(targetPathLabel("scripts", undefined, 1000), "scripts", "undefined pickedAt treated the same as null");
t.eq(targetPathLabel("scripts", 1000, 1000 + 60_000), "scripts (picked 1 minute ago)", "a known pickedAt -> name + 'picked <relative time>' (reuses session.mjs's own relativeTime() -- same wording convention as the session-restore banner)");
t.eq(targetPathLabel(null, null, 1000), "(unnamed folder)", "a missing target name never throws, falls back to a placeholder");
t.eq(targetPathLabel("", 1000, 1000 + 4000), "(unnamed folder) (picked just now)", "an empty-string name also falls back to the placeholder");

// ---- hasDroidixDirChild / nestedDroidixNote --------------------------
// Field fix (2026-08-05): a stale persisted target handle pointed at a
// droidix/droidix/ nest left by the pre-normalization deploy bug -- same
// leaf name as the real folder, so the dialog looked correct while every
// byte landed in garbage. These two are the detection + warning halves.
t.eq(
  hasDroidixDirChild([
    { name: "main.lua", kind: "file" },
    { name: "commands.lua", kind: "file" },
    { name: "droidix", kind: "directory" },
  ]),
  true,
  "a droidix/ DIRECTORY inside a droidix-level folder -> nest detected"
);
t.eq(
  hasDroidixDirChild([
    { name: "main.lua", kind: "file" },
    { name: "ui", kind: "directory" },
    { name: "icons", kind: "directory" },
  ]),
  false,
  "a normal droidix tree's own subdirectories (ui/, icons/) never trip the nest check"
);
t.eq(
  hasDroidixDirChild([{ name: "droidix", kind: "file" }]),
  false,
  "a FILE named droidix is not a nest (directories only)"
);
t.eq(hasDroidixDirChild([]), false, "empty listing -> no nest");
t.eq(hasDroidixDirChild(null), false, "a non-array never throws, reads as no nest");
{
  const note = nestedDroidixNote("droidix");
  t.ok(note.includes('"droidix"'), "the nest warning names the folder explicitly, same convention as folderKindNote()");
  t.ok(note.includes("nested droidix/"), "…says what was found…");
  t.ok(note.toLowerCase().includes("delete"), "…and tells the user the fix (delete the nest)");
}
t.ok(nestedDroidixNote(null).includes("(unnamed folder)"), "a missing target name falls back to the placeholder, never throws");

// ---- sourceUnusableNote ----------------------------------------------
{
  const note = sourceUnusableNote("random-folder");
  t.ok(note.includes('"random-folder"'), "the unusable-source warning names the folder explicitly");
  t.ok(note.includes("main.lua + commands.lua"), "…says exactly what's missing (the droidix marker files)…");
  t.ok(note.includes("Change source…"), "…and points at the one control that fixes it");
}
t.ok(sourceUnusableNote(null).includes("(unnamed folder)"), "a missing source name falls back to the placeholder, never throws");

t.done();
