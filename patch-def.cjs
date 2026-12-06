'use strict';

/**
 * The edits that add a "Restart DeepSeek Harness" entry to the Windows system
 * tray menu.
 *
 * The tray menu is built by `DesktopTray.relabel()` in `lib/main.js`, and the
 * tray is constructed only under `process.platform === "win32"`, so this is a
 * Windows-only surface with exactly two existing entries ("Open" and "Quit").
 *
 * Layout after patching:
 *     打开 DeepSeek Harness
 *     重启 DeepSeek Harness
 *     ────────────────────
 *     退出 DeepSeek Harness
 *
 * Restart joins the two window actions and keeps the existing "separator then
 * quit" grouping the app menu already uses, so Quit stays the last item as in
 * every other DSH menu.
 */

const MARKER = '/* dsh-tray-restart */';

/**
 * A dedicated dictionary key rather than reusing `restartApplication`.
 *
 * `restartApplication` ("重启" / "Restart") already exists and is the fatal
 * recovery dialog's button. Reusing it would silently widen that dialog's
 * button text, so the tray gets its own key — which also lets it carry the
 * full product name, matching its two sibling entries.
 */
const NEW_KEY = 'restartTrayApplication';

/**
 * The night-watch entry.
 *
 * Same story as restart: the tray menu is Electron main-process code, so the
 * entry has to be patched into lib/main.js.
 *
 * Unlike the restart entry this one needs an external script, so the path must
 * be resolved at runtime — a hard-coded absolute path would leak the author's
 * user name into a public repository and would break for everyone else.
 *
 * Resolution order, first existing wins:
 *   1. the DSH_NIGHTWATCH_SCRIPT environment variable (explicit override)
 *   2. nightwatch.ps1 next to the DSH home (~/.dsh/../? no - see below)
 *   3. the per-user documents workspace used by this project
 *
 * The candidate list is emitted into the patch as a small JS array so the app
 * itself decides at click time; nothing is baked in from this machine.
 */
const NIGHTWATCH_KEY = 'nightwatchTrayApplication';

/**
 * JS source for the candidate list, evaluated inside lib/main.js at click time.
 *
 * The first candidate is the install location this project is normally used
 * from (a sibling of the DSH workspace); the rest are fallbacks for a script
 * dropped somewhere handier. Nothing machine-specific is baked in: every path
 * is derived from USERPROFILE or an environment variable, so the published
 * patch carries no author user name.
 */
const NIGHTWATCH_CANDIDATES = `[
\t\t\t\t\tprocess.env.DSH_NIGHTWATCH_SCRIPT,
\t\t\t\t\tjoin(process.env.USERPROFILE || "", "Documents", "deepseek-harness", "default-workspace", "dsh-tray-restart", "nightwatch.ps1"),
\t\t\t\t\tjoin(process.env.USERPROFILE || "", "Documents", "deepseek-harness", "default-workspace", "nightwatch.ps1"),
\t\t\t\t\tjoin(process.env.USERPROFILE || "", "nightwatch.ps1")
\t\t\t\t].filter(Boolean)`;

/**
 * 1+2. Add the new label to each shipped dictionary, next to its siblings.
 *
 * The indentation below is only the *preferred* form. Bundlers have re-indented
 * a whole dictionary before (0.2.2-rc.1 ships `zh` at two tabs while `en` stays
 * at one), so `index.js` falls back to an indentation-insensitive match when a
 * verbatim anchor hits zero times — see `resolveAnchors()` there.
 */
const LOCALE_PATCHES = [
  {
    id: 'zh',
    before: '\t\tquitApplication: "退出 DeepSeek Harness",\n\t\topenApplication: "打开 DeepSeek Harness",\n\t\tquit: "退出",',
    after: '\t\tquitApplication: "退出 DeepSeek Harness",\n\t\topenApplication: "打开 DeepSeek Harness",\n\t\trestartTrayApplication: "重启 DeepSeek Harness",\n\t\tnightwatchTrayApplication: "守夜：空闲后关机",\n\t\tquit: "退出",',
  },
  {
    id: 'en',
    before: '\tquitApplication: "Quit DeepSeek Harness",\n\topenApplication: "Open DeepSeek Harness",\n\tquit: "Quit",',
    after: '\tquitApplication: "Quit DeepSeek Harness",\n\topenApplication: "Open DeepSeek Harness",\n\trestartTrayApplication: "Restart DeepSeek Harness",\n\tnightwatchTrayApplication: "Night watch: shut down when idle",\n\tquit: "Quit",',
  },
];

/**
 * 3. Register the restart action on the tray.
 *
 * The handler copies the app's own restart path verbatim — both the fatal
 * recovery `restart` operation and the development "Restart App and Host" entry
 * do `app.relaunch(); quitWithoutConfirmation();`. `quitWithoutConfirmation()`
 * sets `skipQuitConfirmation`, so the "tasks are running" dialog is skipped: a
 * restart is an explicit decision and those tasks survive the relaunch. The
 * `quitting` guard matches the dev entry's, so a click during an in-flight
 * shutdown is dropped rather than racing it.
 */
const TRAY_CTOR_BEFORE = `\t\t\tquit: () => {
\t\t\t\tapp.quit();
\t\t\t}
\t\t});`;
const TRAY_CTOR_AFTER = `\t\t\tquit: () => {
\t\t\t\tapp.quit();
\t\t\t},
\t\t\t${MARKER} restart: () => {
\t\t\t\tif (quitting) return;
\t\t\t\tapp.relaunch();
\t\t\t\tquitWithoutConfirmation();
\t\t\t},
\t\t\tnightwatch: () => {
\t\t\t\t// Start the one-night babysitter detached: the menu click must return
\t\t\t\t// immediately and the watcher has to outlive this app process.
\t\t\t\tconst fail = (why) => {
\t\t\t\t\t// Running sessions must never be shut down silently, so a failed
\t\t\t\t\t// start says so instead of pretending it is armed.
\t\t\t\t\ttry { new Notification({ title: "Night watch not started", body: why }).show(); } catch {}
\t\t\t\t};
\t\t\t\tconst scriptPath = ${NIGHTWATCH_CANDIDATES}.find((p) => existsSync(p));
\t\t\t\tif (!scriptPath) return fail("nightwatch.ps1 not found; set DSH_NIGHTWATCH_SCRIPT to its path");
\t\t\t\ttry {
\t\t\t\t\t// Start via cmd.exe "start" instead of spawn(powershell, detached).
\t\t\t\t\t// Electron's child_process.spawn hands the child this process's
\t\t\t\t\t// console/job object, so on Windows the watcher dies together with
\t\t\t\t\t// the app even with detached:true and stdio:"ignore" (measured: the
\t\t\t\t\t// spawned powershell disappears as soon as the parent exits).
\t\t\t\t\t// The shell's own "start" builtin creates a genuinely independent
\t\t\t\t\t// process. No -Detach flag: the watcher must run in the foreground
\t\t\t\t\t// of its own hidden console, not relaunch itself a second time.
\t\t\t\t\tconst child = spawn("cmd.exe", ["/c", "start", "", "/b", "powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-File", scriptPath], { detached: true, stdio: "ignore", windowsHide: true });
\t\t\t\t\tchild.on("error", (e) => fail(String(e && e.message ? e.message : e)));
\t\t\t\t\tchild.unref();
\t\t\t\t} catch (e) { fail(String(e && e.message ? e.message : e)); }
\t\t\t}
\t\t});`;

/** 4. Insert the menu items above the separator that precedes Quit. */
const RELABEL_BEFORE = `\t\t\t{ type: "separator" },
\t\t\t{
\t\t\t\tlabel: messages.quitApplication,`;
const RELABEL_AFTER = `\t\t\t{
\t\t\t\t${MARKER} label: messages.restartTrayApplication,
\t\t\t\tclick: () => {
\t\t\t\t\tthis.options.restart();
\t\t\t\t}
\t\t\t},
\t\t\t{
\t\t\t\t// Only zh/en carry the dictionary key; the other six locales would
\t\t\t\t// render "undefined", so fall back to English instead of editing
\t\t\t\t// six more dictionaries.
\t\t\t\tlabel: messages.nightwatchTrayApplication ?? "Night watch: shut down when idle",
\t\t\t\tclick: () => {
\t\t\t\t\tthis.options.nightwatch();
\t\t\t\t}
\t\t\t},
\t\t\t{ type: "separator" },
\t\t\t{
\t\t\t\tlabel: messages.quitApplication,`;

/** Every substitution applied to `lib/main.js`: [id, before, after]. */
const EDITS = [
  ...LOCALE_PATCHES.map((p) => [p.id, p.before, p.after]),
  ['tray-ctor', TRAY_CTOR_BEFORE, TRAY_CTOR_AFTER],
  ['tray-relabel', RELABEL_BEFORE, RELABEL_AFTER],
];

module.exports = { EDITS, MARKER, NEW_KEY, NIGHTWATCH_KEY, NIGHTWATCH_CANDIDATES, TRAY_CTOR_AFTER, RELABEL_AFTER, LOCALE_PATCHES };
