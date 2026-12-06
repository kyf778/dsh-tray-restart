# DSH tray restart

**English** | [简体中文](./README.md)

Adds a **Restart** entry to the DeepSeek Harness desktop (Windows) system tray menu.

The tray originally had just two entries, so restarting meant quitting and reopening by hand:

```
Open DeepSeek Harness
────────────
Quit DeepSeek Harness
```

After patching there are three, with Restart sitting between Open and Quit:

```
Open DeepSeek Harness
Restart DeepSeek Harness
────────────
Quit DeepSeek Harness
```

The wording, grouping and separator match the app's own other menus (the Restart entry
reuses the app's own restart path rather than implementing a separate one).

## Bundled extra: night watch (shut down when idle)

The tray menu also gains a **Night watch: shut down when idle** entry:

```
Open DeepSeek Harness
Restart DeepSeek Harness
Night watch: shut down when idle
────────────
Quit DeepSeek Harness
```

Clicking it starts `nightwatch.ps1` from the same directory. That is a **one-shot** babysitter
for the "leave a few long tasks running overnight, shut the PC down when they finish, and go
to sleep" case:

- every DSH session transcript has been quiet for **5 minutes** and no tool call is running
  → treated as finished
- the keyboard and mouse have also been untouched for **15 minutes** → treated as "the user
  really left"
- both hold → `shutdown /s /f /t 120`, leaving a **2 minute** window to change your mind
- after **8 hours** without idleness it gives up and does **not** shut down
- registers no scheduled task, writes no registry key, adds no startup item — nothing
  survives the shutdown, so the next boot is untouched

"Finished" is decided from the last write time of the session transcripts
(`~/.dsh/sessions/**/session.v4.jsonl*`, rewritten on every model step and every tool result),
not from whether a child process exists. That child only lives while a tool call is actually
executing, so using it as the signal would mistake a live session for an idle one.

You can skip the menu and double-click the three `.cmd` files instead:

| File | Purpose |
| --- | --- |
| `nightwatch-start.cmd` | start the watch |
| `nightwatch-status.cmd` | print the current verdict (busy / idle) |
| `nightwatch-cancel.cmd` | stop the watch and abort a shutdown countdown |

`nightwatch.ps1` accepts these switches; the defaults produce the behaviour above:

```powershell
-QuietMinutes 5        # how long sessions must be quiet to count as finished
-UserIdleMinutes 15    # how long the user must be away
-Grace 120             # countdown before shutdown, in seconds
-MaxHours 8            # give up (without shutting down) after this long
-DryRun                # log the decision only, never shut down
-Status                # print one verdict and exit
-Cancel                # stop a running watch
```

The script is looked up in this order, first existing wins; set `DSH_NIGHTWATCH_SCRIPT` to
point somewhere else:

1. `$env:DSH_NIGHTWATCH_SCRIPT`
2. `%USERPROFILE%\Documents\deepseek-harness\default-workspace\dsh-tray-restart\nightwatch.ps1`
3. `%USERPROFILE%\Documents\deepseek-harness\default-workspace\nightwatch.ps1`
4. `%USERPROFILE%\nightwatch.ps1`

If no script is found the click does not fail silently: a "Night watch not started"
notification explains why.

## Why this isn't an ordinary plugin

DSH's plugin system (`cordis.patch.yml`) can only compose **backend services**, whereas the
tray icon is created by the `DesktopTray` class inside the Electron **main process**, out of
reach of the plugin API. So this patches the main-process file directly.

Specifically it patches `lib/main.js` inside `resources/app.asar`, in four places:

| Location | Change |
| --- | --- |
| Chinese dictionary | adds `restartTrayApplication: "重启 DeepSeek Harness"` |
| English dictionary | adds `restartTrayApplication: "Restart DeepSeek Harness"` |
| Tray constructor | registers the `restart` action |
| Tray menu | inserts the item between Open and Quit |

The new dictionary key is **added separately** rather than reusing the existing
`restartApplication` (that one is the crash-recovery dialog's button label), so no other
screen's wording changes.

## Install

Requires Node.js 18+.

**On Windows the install script is recommended** — it handles the "file is locked because the
app is running" problem for you:

```bat
git clone https://github.com/kyf778/dsh-tray-restart.git
cd dsh-tray-restart
install.cmd
```

When it finds Harness running, the script offers to close it, applies the patch, and then
offers to reopen it.

**Or use the Node command directly** (quit Harness completely first):

```bash
node index.js apply
```

> On Windows `resources/app.asar` is **locked** while Harness runs, so you must quit the app
> (tray → Quit) before patching, otherwise the write fails. The script detects this and says so.

After seeing `Patched lib/main.js`, reopen DeepSeek Harness and right-click the tray icon to
find "Restart DeepSeek Harness".

If the app is installed somewhere non-standard:

```bat
install.cmd -Asar "D:\path\to\app.asar"
node index.js apply --asar "D:\path\to\app.asar"   # or set DSH_ASAR
```

Available commands:

| Command | Purpose |
| --- | --- |
| `install.cmd` | One-click install (closes/reopens Harness for you) |
| `uninstall.cmd` | One-click revert |
| `node index.js status` | Show patch state, the app version, and which version the backup belongs to |
| `node index.js diag` | Dump a support report: version, state, and how many times each anchor matches |
| `node index.js apply` | Apply the patch (backs up first, safe to re-run) |
| `node index.js restore` | Restore from the backup (refuses a cross-version backup) |
| `node index.js restore --force` | Restore even when the backup is from another version |
| `node index.js verify` | Re-check the integrity of every file in the asar |

> If PowerShell complains about unsigned scripts, that is Windows' default execution policy;
> `install.cmd` / `uninstall.cmd` already pass `-ExecutionPolicy Bypass`, so use those and you
> won't hit it.

## Safety

This modifies a binary bundle in the app's install directory, so it takes these precautions:

- **Back up first.** The first `apply` stores the original `app.asar` as
  `app.asar.dsh-tray-restart.bak`, and `restore` brings back a byte-identical copy.
- **The backup knows which build it belongs to.** A sidecar
  `app.asar.dsh-tray-restart.json` records the app version it was taken from and the backup's
  own SHA-256. After an app update the stale backup is discarded and rebuilt — otherwise
  `restore` would quietly swap the current release for the previous one.
- **A cross-version restore is refused.** `restore` stops when the backup's version differs
  from the installed one; pass `--force` to override it deliberately.
- **A damaged backup is never written back.** The SHA-256 is verified first, so a corrupt
  backup cannot be copied over a working install.
- **Touch one file only.** Rewriting copies the other 11,469-ish files unchanged and replaces
  only `lib/main.js`; the tests compare per-file hashes to prove it.
- **Anchors must be unique.** Each of the four match strings may appear exactly once; if any
  one fails to match, the script aborts immediately and **writes nothing**. If a DSH upgrade
  changes that code, the script refuses to run rather than corrupting the file.
- **Re-indentation is not a change.** A match string is tried verbatim first; when that misses,
  the same block is retried with leading whitespace ignored — the bundler does re-indent whole
  dictionaries between releases (0.2.2-rc.1 moved `zh` from one tab to two). Only when the
  retry also finds no single place does the script give up.
- **Recompute integrity.** Every file in the asar carries an `integrity` record, recomputed
  after patching.
- **Idempotent.** An already-patched file is reported as such instead of being patched twice.

Verified on:

| DeepSeek Harness | Result |
| --- | --- |
| **0.2.2-rc.1** | the `zh` dictionary now sits at two tabs (the `en` one still at one); the patch gained an indentation-insensitive fallback for this, all four anchors match exactly once, full suite passes |
| **0.2.1-rc.5** | all four anchors match exactly once; full suite passes (the tray code in `lib/main.js` is unchanged since rc.3) |
| **0.2.1-rc.3** | all four anchors match exactly once; full suite passes |
| **0.2.0-rc.2** (app version 44.0.0, `dshBuildCommit` `04f392c`) | the original development target |

## After upgrading DeepSeek Harness

An app upgrade **replaces `resources/` wholesale**: the patch is gone, and so is the old
`app.asar.dsh-tray-restart.bak`. **Just run `install.cmd` (or `node index.js apply`) again
after upgrading.**

If an upgrade leaves the backup behind (a manual overwrite install, say), `apply` notices
that the backup's recorded version no longer matches and rebuilds it before patching, so no
misleading file is left for `restore` to trip over.

Thanks to the anchor mechanism, if the new version's `lib/main.js` has a different structure
the script stops safely and writes nothing — in that case open an issue with the version
number. `node index.js diag` prints the version, the patch state, the backup's version and
the anchor match counts, which is exactly what an issue needs.

## Tests

```bash
node test/run-tests.cjs
```

The tests all run against a **copy** of `app.asar` in a temp directory and never touch your
installed app. They cover 63 checks: header byte round-trip, the Pickle alignment invariant,
per-file hash comparison before and after patching, integrity, syntax, tray menu behaviour
(including the race guard that ignores clicks while shutting down), idempotency,
byte-identical restore, safe abort on anchor mismatch, the version-stamped backup
(cross-version restore refused, stale backup rebuilt, damaged backup refused, a legacy
unversioned backup accepted only when it is byte-identical to the asar), and patching a build
whose dictionary was re-indented.

If `app.asar` isn't found, it prints SKIP rather than failing.

## Uninstall

```bat
uninstall.cmd
```

Or quit Harness and restore by hand:

```bash
node index.js restore
```

If the backup predates an app upgrade, `restore` refuses to run (that would downgrade the
app). Add `--force` when you really mean it:

```bash
node index.js restore --force
```

Then delete the repository folder.

## Compatibility

- **Windows only.** The tray's `DesktopTray` class is itself constructed inside a
  `process.platform === "win32"` branch; macOS / Linux have no such menu.
- Desktop (Electron) only — `dsh web` has no tray.

## Author's note

Having to quit and then hunt for the icon on the desktop every time I wanted to restart was
genuinely annoying. Since the official menu already had the wording and logic for Restart,
the obvious move was to put it in the tray.

Enjoy — and a star in the top-right corner is appreciated if you find it useful.

## License

MIT
