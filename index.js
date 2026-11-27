#!/usr/bin/env node
'use strict';

/**
 * dsh-tray-restart — add a "Restart DeepSeek Harness" entry to the Windows
 * system tray menu of the DeepSeek Harness desktop app.
 *
 * The tray menu lives in the Electron main bundle (`lib/main.js` inside
 * `resources/app.asar`), which no plugin API can reach: DSH's `cordis.patch.yml`
 * composes backend services only. So this patches the asar directly, with a
 * byte-exact rewrite (every untouched file is copied verbatim and its
 * `integrity` record preserved) plus a full backup for one-command rollback.
 *
 * Usage:
 *   node index.js status            is the patch applied?
 *   node index.js apply             patch (idempotent; backs up first)
 *   node index.js restore           put the backup back
 *   node index.js verify            re-check every entry's integrity
 */

const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const crypto = require('node:crypto');
const { readHeader, walk, readEntry, rewrite, integrity } = require('./asar.cjs');
const { EDITS, MARKER } = require('./patch-def.cjs');

const TARGET = 'lib/main.js';

/** Explicit `--asar <path>` / `--asar=<path>` override, if given. */
function asarOverride(argv) {
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--asar') return argv[i + 1] ?? '';
    if (a.startsWith('--asar=')) return a.slice('--asar='.length);
  }
  return undefined;
}

/** Locate app.asar: explicit override, else the standard install paths. */
function findAsar(argv = process.argv) {
  const cli = asarOverride(argv);
  if (cli !== undefined) {
    if (!cli) {
      console.error('--asar needs a path, e.g. --asar "D:\\path\\to\\app.asar"');
      process.exit(1);
    }
    if (!fs.existsSync(cli)) {
      console.error('No such file:', cli);
      process.exit(1);
    }
    // A directory is an unpacked install, not an archive - let locateTarget
    // hand it to the dir path rather than trying to read it as a file.
    if (isDir(cli)) return null;
    return cli;
  }
  if (process.env.DSH_ASAR) {
    if (isDir(process.env.DSH_ASAR)) return null;
    return process.env.DSH_ASAR;
  }
  for (const c of asarCandidates()) if (c && fs.existsSync(c)) return c;
  return null;
}

function isDir(p) {
  try { return fs.statSync(p).isDirectory(); } catch { return false; }
}

/** The standard app.asar locations, in probe order. */
function asarCandidates() {
  const out = [];
  if (process.platform === 'win32') {
    if (process.env.LOCALAPPDATA) {
      out.push(path.join(process.env.LOCALAPPDATA, 'Programs', 'DeepSeek Harness', 'resources', 'app.asar'));
    }
    out.push('C:\\Users\\' + (process.env.USERNAME || '') + '\\AppData\\Local\\Programs\\DeepSeek Harness\\resources\\app.asar');
  } else if (process.platform === 'darwin') {
    out.push('/Applications/DeepSeek Harness.app/Contents/Resources/app.asar');
  } else {
    out.push('/opt/DeepSeek Harness/resources/app.asar');
  }
  return out;
}

/**
 * An unpacked install: `resources/app/lib/main.js` instead of a packed asar.
 *
 * This layout appears when something extracts the archive in place (the
 * `dsh-purge` community bundle does exactly that, renaming the original to
 * `app.asar.purge-disabled` and unpacking `app/`). Electron only reads
 * `resources/app` when `app.asar` is absent, so the directory is the live copy
 * and the archive beside it is dead weight. `resources/app.asar.unpacked`
 * alone is NOT this case - that directory accompanies a working asar.
 *
 * The target file is patched in place, so the "backup" here is a copy of
 * lib/main.js itself, not of an archive.
 */
function findUnpackedApp(argv = process.argv) {
  const overridden = asarOverride(argv)
  if (overridden !== undefined) {
    // An explicit --asar may also point at an unpacked app directory.
    return overridden && fs.existsSync(path.join(overridden, 'lib', 'main.js')) ? overridden : null
  }
  if (process.env.DSH_ASAR) {
    const p = process.env.DSH_ASAR
    return fs.existsSync(path.join(p, 'lib', 'main.js')) ? p : null
  }
  const bases = []
  if (process.platform === 'win32' && process.env.LOCALAPPDATA) {
    bases.push(path.join(process.env.LOCALAPPDATA, 'Programs', 'DeepSeek Harness', 'resources', 'app'))
  }
  if (process.platform === 'win32') {
    bases.push('C:\\Users\\' + (process.env.USERNAME || '') + '\\AppData\\Local\\Programs\\DeepSeek Harness\\resources\\app')
  }
  for (const b of bases) {
    if (b && fs.existsSync(path.join(b, 'lib', 'main.js'))) return b
  }
  return null
}

/**
 * Resolve what to operate on: `{kind:'asar', path}` or `{kind:'dir', path}`.
 *
 * A packed asar wins when both exist, because that is what Electron actually
 * loads in that configuration - resources/app is ignored while app.asar is
 * present. Returns null when neither is usable.
 */
function locateTarget(argv = process.argv) {
  const asar = findAsar(argv)
  if (asar) return { kind: 'asar', path: asar }
  const dir = findUnpackedApp(argv)
  if (dir) return { kind: 'dir', path: dir }
  return null
}

function backupPathFor(asar) {
  return asar + '.dsh-tray-restart.bak';
}

/** Read the target entry's text out of an asar without writing anything. */
function readTarget(asarPath) {
  const fd = fs.openSync(asarPath, 'r');
  try {
    const { header, base } = readHeader(fd);
    const entries = walk(header.files, '');
    const hit = entries.find((e) => e.path === TARGET);
    if (!hit) return null;
    if (hit.node.unpacked) {
      throw new Error(`${TARGET} is unpacked; unsupported`);
    }
    return readEntry(fd, base, hit.node).toString('utf8');
  } finally {
    fs.closeSync(fd);
  }
}

function sha256File(p) {
  return crypto.createHash('sha256').update(fs.readFileSync(p)).digest('hex');
}

// --- target abstraction ---------------------------------------------------
//
// Two shapes have to be supported since 2026-11-27:
//
//   asar  resources/app.asar            - the normal packaged install
//   dir   resources/app/lib/main.js     - an unpacked install (dsh-purge
//                                          extracts the archive and renames the
//                                          original to app.asar.purge-disabled)
//
// Everything above this line deals in archive offsets; everything below works
// on "read the text / write the text / where is the backup" so the commands do
// not care which shape they got.

/** Read the target file's text for either shape. Null when it is absent. */
function readTargetText(target) {
  if (target.kind === 'asar') return readTarget(target.path);
  try {
    return fs.readFileSync(path.join(target.path, TARGET), 'utf8');
  } catch {
    return null;
  }
}

/** Write the target file's text for either shape. */
function writeTargetText(target, text) {
  if (target.kind === 'asar') {
    const ok = rewrite(target.path, (header, entries, contents) => {
      const hit = entries.find((e) => e.path === TARGET);
      if (!hit) throw new Error(`${TARGET} vanished mid-write`);
      contents.set(hit.node, Buffer.from(text, 'utf8'));
    });
    return ok;
  }
  const file = path.join(target.path, TARGET);
  const tmp = file + '.dsh-tray-restart.tmp';
  fs.writeFileSync(tmp, text, 'utf8');
  fs.renameSync(tmp, file);
  return true;
}

/** The app version, preferring the manifest next to the target. */
function readVersion(target) {
  if (target.kind === 'asar') return readAppVersion(target.path);
  try {
    const txt = fs.readFileSync(path.join(target.path, 'package.json'), 'utf8').replace(/^\uFEFF/, '');
    const m = /"version"\s*:\s*"([^"]+)"/.exec(txt);
    return m ? m[1] : null;
  } catch {
    return null;
  }
}

/**
 * Where the pristine copy lives.
 *
 * For an asar that is the archive beside it; for an unpacked install it is the
 * single file being edited. `restore` is therefore a one-file copy in the
 * latter case, which is also why `verify` (which re-hashes every packed entry)
 * has no meaning there.
 */
function backupPathForTarget(target) {
  return target.kind === 'asar'
    ? target.path + '.dsh-tray-restart.bak'
    : path.join(target.path, TARGET + '.dsh-tray-restart.bak');
}

function metaPathForTarget(target) {
  return target.kind === 'asar'
    ? target.path + '.dsh-tray-restart.json'
    : path.join(target.path, TARGET + '.dsh-tray-restart.json');
}

function targetFileOf(target) {
  return target.kind === 'asar' ? target.path : path.join(target.path, TARGET);
}

/**
 * The app version from the packaged root package.json, or null.
 *
 * That file starts with a UTF-8 BOM and, in shipped builds, is missing its
 * closing brace — so a strict JSON.parse is not an option. Read the first
 * `"version"` field directly instead; the root entry is the app's own manifest,
 * so the first match is the one we want.
 */
function readAppVersion(asar) {
  try {
    const fd = fs.openSync(asar, 'r');
    try {
      const { header, base } = readHeader(fd);
      const hit = walk(header.files, '').find((e) => e.path === 'package.json');
      if (!hit || hit.node.unpacked) return null;
      const txt = readEntry(fd, base, hit.node).toString('utf8').replace(/^\uFEFF/, '');
      const m = /"version"\s*:\s*"([^"]+)"/.exec(txt);
      return m ? m[1] : null;
    } finally {
      fs.closeSync(fd);
    }
  } catch {
    return null;
  }
}

function metaPathFor(asar) {
  return asar + '.dsh-tray-restart.json';
}

function readMeta(asar) {
  try {
    return JSON.parse(fs.readFileSync(metaPathFor(asar), 'utf8'));
  } catch {
    return null;
  }
}

function writeMeta(asar, meta) {
  fs.writeFileSync(metaPathFor(asar), JSON.stringify(meta, null, 2) + '\n', 'utf8');
}

/** Shape-aware variants of the metadata helpers above. */
function readMetaFor(target) {
  try {
    return JSON.parse(fs.readFileSync(metaPathForTarget(target), 'utf8'));
  } catch {
    return null;
  }
}

function writeMetaFor(target, meta) {
  fs.writeFileSync(metaPathForTarget(target), JSON.stringify(meta, null, 2) + '\n', 'utf8');
}

/**
 * Ensure the backup is a pristine copy of the CURRENT build, for either shape.
 *
 * An app update replaces the app files wholesale but leaves the old backup
 * behind. Trusting that stale file would make `restore` silently downgrade the
 * app to the previous release, so a backup recorded for a different version is
 * thrown away and re-created. A backup with no metadata is accepted only when
 * it is byte-identical to the current target (the pre-metadata layout).
 */
function ensureBackupFor(target, appVersion) {
  const backup = backupPathForTarget(target);
  const file = targetFileOf(target);
  const meta = readMetaFor(target);

  if (fs.existsSync(backup)) {
    const recorded = meta && meta.appVersion ? meta.appVersion : null;
    const sameBuild = recorded
      ? recorded === appVersion
      : appVersion !== null && sha256File(backup) === sha256File(file);
    if (sameBuild) {
      if (!meta) {
        writeMetaFor(target, {
          appVersion,
          backupSha256: sha256File(backup),
          createdAt: new Date().toISOString(),
        });
      }
      console.log(`Backup already exists for ${appVersion || 'this build'} (keeping it):`, backup);
      return backup;
    }
    console.log(`Backup belongs to ${recorded || 'an unknown build'}, but the app is now ${appVersion || 'unknown'} — re-creating it.`);
    fs.rmSync(backup, { force: true });
    fs.rmSync(metaPathForTarget(target), { force: true });
  }

  fs.copyFileSync(file, backup);
  writeMetaFor(target, {
    appVersion: appVersion || null,
    backupSha256: sha256File(backup),
    createdAt: new Date().toISOString(),
  });
  console.log(`Backup for ${appVersion || 'current build'}:`, backup);
  return backup;
}

/**
 * Ensure the backup next to `asar` is a pristine copy of the CURRENT build.
 *
 * An app update replaces app.asar wholesale but leaves the old backup behind.
 * Trusting that stale file would make `restore` silently downgrade the app to
 * the previous release, so a backup recorded for a different version is thrown
 * away and re-created. A backup with no metadata is accepted only when it is
 * byte-identical to the current asar (the pre-metadata layout).
 */
function ensureBackup(asar, appVersion) {
  const backup = backupPathFor(asar);
  const meta = readMeta(asar);

  if (fs.existsSync(backup)) {
    const recorded = meta && meta.appVersion ? meta.appVersion : null;
    const sameBuild = recorded
      ? recorded === appVersion
      : appVersion !== null && sha256File(backup) === sha256File(asar);
    if (sameBuild) {
      if (!meta) {
        writeMeta(asar, {
          appVersion,
          backupSha256: sha256File(backup),
          createdAt: new Date().toISOString(),
        });
      }
      console.log(`Backup already exists for ${appVersion || 'this build'} (keeping it):`, backup);
      return backup;
    }
    console.log(`Backup belongs to ${recorded || 'an unknown build'}, but the app is now ${appVersion || 'unknown'} — re-creating it.`);
    fs.rmSync(backup, { force: true });
    fs.rmSync(metaPathFor(asar), { force: true });
  }

  fs.copyFileSync(asar, backup);
  writeMeta(asar, {
    appVersion: appVersion || null,
    backupSha256: sha256File(backup),
    createdAt: new Date().toISOString(),
  });
  console.log(`Backup for ${appVersion || 'current build'}:`, backup);
  return backup;
}

const leadingWs = (s) => /^[ \t]*/.exec(s)[0];
const escapeRe = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

/** Non-overlapping literal occurrences of `needle` in `src`. */
function countOccurrences(src, needle) {
  let i = 0, c = 0;
  while ((i = src.indexOf(needle, i)) >= 0) { c++; i++; }
  return c;
}

/**
 * A regex that matches `text` while tolerating any leading whitespace on each
 * line, capturing the indentation of the first one.
 *
 * The anchors are exact on purpose: a bundle that reorders or renames anything
 * must abort rather than get patched in the wrong place. But indentation is not
 * semantic, and the bundler does change it between releases — 0.2.2-rc.1 ships
 * the whole `zh` dictionary at two tabs instead of one — so a verbatim anchor
 * that misses is retried with this looser matcher.
 */
function looseRegex(text) {
  const body = text.split('\n').map((line, i) => {
    const rest = line.slice(leadingWs(line).length);
    return (i === 0 ? '^([ \\t]*)' : '^[ \\t]*') + escapeRe(rest);
  }).join('\n');
  return new RegExp(body, 'm');
}

function looseCount(src, text) {
  const re = new RegExp(looseRegex(text).source, 'mg');
  const hit = src.match(re);
  return hit ? hit.length : 0;
}

/**
 * Resolve every edit against `src`: prefer the verbatim anchor, fall back to
 * the indentation-insensitive one. Each result reports `count` — the number of
 * places it can be applied — and `how`: 'exact', 'loose' or 'none'.
 *
 * For a loose match the concrete `before` is the text actually found and
 * `after` is re-indented to match it, so the inserted lines line up with the
 * block they join.
 */
function resolveAnchors(src) {
  return EDITS.map(([id, before, after]) => {
    const exact = countOccurrences(src, before);
    if (exact > 0) return { id, before, after, how: 'exact', count: exact };

    const times = looseCount(src, before);
    if (times !== 1) return { id, before, after, how: 'none', count: 0 };

    const found = looseRegex(before).exec(src);
    if (!found) return { id, before, after, how: 'none', count: 0 };
    const ind = found[1];
    const from = leadingWs(after);
    const reindented = ind === from
      ? after
      : after.split('\n')
        .map((l) => (l.startsWith(from) ? ind + l.slice(from.length) : l))
        .join('\n');
    return { id, before: found[0], after: reindented, how: 'loose', count: 1 };
  });
}

/**
 * 'applied' — every patched fragment is present.
 * 'absent'  — no trace of the patch.
 * 'partial' — marker present but incomplete: refuse to touch it.
 *
 * The "applied" probe ignores indentation for the same reason the anchors do:
 * an already-patched build whose surrounding block got re-indented is patched,
 * not broken.
 */
function detect(src) {
  if (EDITS.every(([, , after]) => looseCount(src, after) >= 1)) return 'applied';
  return src.includes(MARKER) ? 'partial' : 'absent';
}

function apply() {
  const target = locateTarget();
  if (!target) {
    console.error('Could not find app.asar or an unpacked resources/app.');
    console.error('Set DSH_ASAR=<path to app.asar or to resources/app>.');
    process.exit(1);
  }
  const src = readTargetText(target);
  if (src === null) {
    console.error(`Could not find ${TARGET} in ${target.path}.`);
    process.exit(1);
  }

  const state = detect(src);
  if (state === 'applied') {
    console.log('Already patched — nothing to do.');
    return;
  }
  if (state === 'partial') {
    console.error('Found a partial patch. Run "restore" first, then apply again.');
    process.exit(1);
  }

  // Every anchor must apply in exactly one place, or the edit is unsafe.
  const anchors = resolveAnchors(src);
  for (const a of anchors) {
    if (a.count !== 1) {
      console.error(`Anchor "${a.id}" occurs ${a.count} times (expected 1). The app version may differ; aborting.`);
      process.exit(1);
    }
    if (a.how === 'loose') console.log(`Anchor "${a.id}": indentation differs from the recorded form; matching it loosely.`);
  }

  const backup = ensureBackupFor(target, readVersion(target));

  let cur = src;
  for (const a of anchors) cur = cur.replace(a.before, () => a.after);

  if (!writeTargetText(target, cur)) { console.error('Patch failed.'); process.exit(1); }

  const patched = readTargetText(target);
  if (detect(patched) !== 'applied') {
    console.error('Post-check failed; restoring backup.');
    fs.copyFileSync(backup, targetFileOf(target));
    process.exit(1);
  }
  console.log(`Patched ${TARGET} in ${target.path}`);
  console.log('Restart DeepSeek Harness for the new tray entry to appear.');
}

function restore(force = false) {
  const target = locateTarget();
  if (!target) { console.error('Could not find app.asar or an unpacked resources/app.'); process.exit(1); }
  const backup = backupPathForTarget(target);
  if (!fs.existsSync(backup)) {
    console.error('No backup found at', backup);
    process.exit(1);
  }

  const meta = readMetaFor(target);
  const current = readVersion(target);
  if (meta && meta.appVersion && current && meta.appVersion !== current) {
    if (!force) {
      console.error(`The backup is from ${meta.appVersion}, but the installed app is ${current}.`);
      console.error('Restoring it would replace the current build with an older one.');
      console.error('Re-run with --force if that is really what you want.');
      process.exit(1);
    }
    console.log(`WARNING: restoring ${meta.appVersion} over ${current} (--force).`);
  }
  if (meta && meta.backupSha256 && sha256File(backup) !== meta.backupSha256) {
    console.error('The backup file is damaged (hash mismatch); refusing to restore it.');
    process.exit(1);
  }

  fs.copyFileSync(backup, targetFileOf(target));
  console.log('Restored original', TARGET, 'from', backup);
  console.log('Restart DeepSeek Harness.');
}

function status() {
  const target = locateTarget();
  if (!target) { console.error('Could not find app.asar or an unpacked resources/app.'); process.exit(1); }
  const src = readTargetText(target);
  if (src === null) { console.error(`No ${TARGET} in ${target.path}.`); process.exit(1); }
  const state = detect(src);
  const backup = backupPathForTarget(target);
  const meta = readMetaFor(target);
  const hasBackup = fs.existsSync(backup);
  console.log('layout :', target.kind === 'asar' ? 'packed (app.asar)' : 'unpacked (resources/app)');
  console.log('target :', target.path);
  console.log('version:', readVersion(target) || '(unknown)');
  console.log('file   :', TARGET);
  console.log('state  :', state);
  console.log('backup :', hasBackup
    ? backup + (meta && meta.appVersion ? ` (${meta.appVersion})` : '')
    : '(none)');
}

/**
 * Everything needed to tell whether this app build is still patchable: the
 * version, the patch state, which backup is on disk, and how many times each
 * anchor occurs (exactly 1 is required). Meant to be pasted into an issue.
 */
function diag() {
  const target = locateTarget();
  if (!target) { console.error('Could not find app.asar or an unpacked resources/app.'); process.exit(1); }
  const src = readTargetText(target);
  if (src === null) { console.error(`No ${TARGET} in ${target.path}.`); process.exit(1); }

  const meta = readMetaFor(target);
  const backup = backupPathForTarget(target);
  const state = detect(src);
  console.log('layout  :', target.kind === 'asar' ? 'packed (app.asar)' : 'unpacked (resources/app)');
  console.log('target  :', target.path);
  console.log('version :', readVersion(target) || '(unknown)');
  console.log('state   :', state);
  console.log('backup  :', fs.existsSync(backup)
    ? `${backup} (${meta && meta.appVersion ? meta.appVersion : 'unversioned'})`
    : '(none)');
  console.log('anchors :');
  // Each line reads: exact occurrences of the UNPATCHED anchor, then how it
  // resolved. On an already-patched build the anchor is supposed to be gone —
  // it was replaced by `after` — so a zero there is health, not breakage.
  // Only the `before` that survives patching (tray-relabel reuses its own
  // text) keeps a count of 1. Reporting "expected 1" for the consumed ones
  // read as "the patch is broken" every time a healthy build was inspected.
  for (const a of resolveAnchors(src)) {
    const note = state === 'applied'
      ? (a.count === 0 ? '   (consumed by the patch - expected on a patched build)' : '')
      : a.count === 1
        ? (a.how === 'loose' ? '   (indentation differs - loose match)' : '')
        : '   <-- expected 1';
    console.log(`  ${a.id.padEnd(12)} ${a.count}${note}`);
  }
  if (state === 'applied') {
    console.log('note    : patched fragments are all present; anchors listed above');
    console.log('          are the pre-patch text and are expected to read 0.');
  }
}

/** Re-derive integrity for every packed entry and compare with the header. */
function verify() {
  const target = locateTarget();
  if (!target) { console.error('Could not find app.asar or an unpacked resources/app.'); process.exit(1); }
  if (target.kind !== 'asar') {
    // Nothing to re-hash: an unpacked install has no archive header to lie.
    console.log('verify: unpacked install, no archive integrity to check');
    console.log(`target: ${targetFileOf(target)}`);
    console.log('OK');
    return;
  }
  const fd = fs.openSync(target.path, 'r');
  let bad = 0, n = 0;
  try {
    const { header, base } = readHeader(fd);
    for (const e of walk(header.files, '')) {
      if (e.node.unpacked) continue;
      const buf = readEntry(fd, base, e.node);
      n++;
      const got = integrity(buf);
      const same = got.hash === e.node.integrity.hash &&
        got.blocks.length === e.node.integrity.blocks.length &&
        got.blocks.every((b, i) => b === e.node.integrity.blocks[i]);
      if (!same) { bad++; console.error('MISMATCH', e.path); }
    }
  } finally { fs.closeSync(fd); }
  console.log(`verify: ${n} packed entries, ${bad} mismatches`);
  if (bad) process.exit(1);
  console.log('OK');
}

const argv = process.argv.slice(2);
const COMMANDS = ['status', 'apply', 'restore', 'verify', 'diag'];
// The command is the first bare word; flags (`--force`) and `--asar <path>`
// may appear before or after it.
const cmd = argv[0] && !argv[0].startsWith('-')
  ? argv[0]
  : (argv.find((a) => COMMANDS.includes(a)) || 'status');
const force = argv.includes('--force');
switch (cmd) {
  case 'apply': apply(); break;
  case 'restore': restore(force); break;
  case 'status': status(); break;
  case 'verify': verify(); break;
  case 'diag': diag(); break;
  default:
    console.error('Unknown command:', cmd);
    console.error('Usage: node index.js <status|apply|restore|verify|diag> [--force] [--asar <path>]');
    process.exit(1);
}
