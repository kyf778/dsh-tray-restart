<#
  nightwatch.ps1   v1  --  ONE-NIGHT babysitter, not a persistent task.

  What it does
    You start it, walk away, go to sleep. It watches every DeepSeek Harness
    session on this machine; once NOTHING has moved for $QuietMinutes, it shuts
    the PC down with an abort window.

  Why it leaves nothing behind
    It registers no scheduled task, writes no registry key, hooks no startup
    item. It is a plain background process. When the machine powers off the
    process simply ceases to exist. Next boot is untouched.

  How "finished" is decided (two hard signals, both must be clear)
    1. No session transcript written for $QuietMinutes
       (~/.dsh/sessions/**/session.v4.jsonl*  is rewritten on every model step
        and every tool result)
    2. No dsh-subprocess-local child alive (a tool call is executing right now)

    This watcher is an ordinary process, not a DSH session, so it writes no
    transcript of its own and can never keep itself busy.

  Safety
    * user presence: if the keyboard/mouse moved within $UserIdleMinutes it
      will NOT power off -- someone is still up
    * abort window: shutdown /s /f /t $Grace, cancel with  shutdown /a
    * give-up time: after $MaxHours of watching it exits WITHOUT shutting down

  Usage
    powershell -File nightwatch.ps1            watch and shut down when idle
    powershell -File nightwatch.ps1 -DryRun    rehearse: log the decision only
    powershell -File nightwatch.ps1 -Status    print one probe and exit
    powershell -File nightwatch.ps1 -Cancel    stop a running watcher
    powershell -File nightwatch.ps1 -Detach    relaunch hidden and return

  NOTE: keep this file pure ASCII. powershell.exe 5.1 decodes a BOM-less file as
  GBK, and non-ASCII bytes then break the parser.
#>
param(
  [int]$QuietMinutes    = 5,
  [int]$UserIdleMinutes = 15,
  [int]$Grace           = 120,
  [int]$MaxHours        = 8,
  [int]$PollSeconds     = 30,
  [string]$SessionRoot  = '',
  [switch]$DryRun,
  [switch]$Status,
  [switch]$Cancel,
  [switch]$Detach,
  [switch]$IgnoreToolCalls
)

$ErrorActionPreference = 'Continue'

$pidFile = Join-Path $env:TEMP 'dsh-nightwatch.pid'
$logFile = Join-Path $env:TEMP 'dsh-nightwatch.log'
$scriptPath = $PSCommandPath

function Log([string]$s) {
  $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
  try { Add-Content -LiteralPath $logFile -Value "$ts  $s" -Encoding UTF8 -ErrorAction Stop } catch { }
}

# ---------------- cancel ----------------
if ($Cancel) {
  if (Test-Path -LiteralPath $pidFile) {
    $oldPid = [int](Get-Content -LiteralPath $pidFile -Raw).Trim()
    $p = Get-Process -Id $oldPid -ErrorAction SilentlyContinue
    if ($p) { Stop-Process -Id $oldPid -Force -ErrorAction SilentlyContinue; Write-Output "cancelled watcher pid=$oldPid" }
    else    { Write-Output "no live process for pid=$oldPid" }
    Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
  } else {
    Write-Output 'no watcher running'
  }
  exit 0
}

# ---------------- last user input ----------------
function Get-UserIdleSeconds {
  try {
    if (-not ('DshNightIdle' -as [type])) {
      Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class DshNightIdle {
  [StructLayout(LayoutKind.Sequential)]
  struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
  [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);
  [DllImport("kernel32.dll")] static extern uint GetTickCount();
  public static uint Seconds() {
    LASTINPUTINFO li = new LASTINPUTINFO();
    li.cbSize = (uint)Marshal.SizeOf(li);
    if (!GetLastInputInfo(ref li)) return 0;
    return (GetTickCount() - li.dwTime) / 1000;
  }
}
'@ -ErrorAction SilentlyContinue
    }
    return [int][DshNightIdle]::Seconds()
  } catch { return 0 }
}

# ---------------- activity probes ----------------
function Get-NewestTranscriptWrite {
  $root = if ($SessionRoot) { $SessionRoot } else { Join-Path $env:USERPROFILE '.dsh\sessions' }
  $newest = [datetime]::MinValue
  $count  = 0
  if (-not (Test-Path -LiteralPath $root)) { return [pscustomobject]@{ Newest = $newest; Count = 0 } }
  try {
    $enum = [System.IO.Directory]::EnumerateFiles($root, 'session.v4.jsonl*', [System.IO.SearchOption]::AllDirectories)
    foreach ($f in $enum) {
      $count++
      try { $t = [System.IO.File]::GetLastWriteTime($f) } catch { continue }
      if ($t -gt $newest) { $newest = $t }
    }
  } catch { }
  return [pscustomobject]@{ Newest = $newest; Count = $count }
}

function Test-ToolRunning {
  if ($IgnoreToolCalls) { return $false }
  try {
    return [bool](Get-CimInstance Win32_Process -Filter "Name='DeepSeek Harness.exe'" -ErrorAction Stop |
      Where-Object { $_.CommandLine -and $_.CommandLine.Contains('dsh-subprocess-local') } |
      Select-Object -First 1)
  } catch { return $false }
}

# ---------------- status / detach ----------------
if ($Status) {
  $w = Get-NewestTranscriptWrite
  $tool = Test-ToolRunning
  $idle = Get-UserIdleSeconds
  $since = if ($w.Newest -eq [datetime]::MinValue) { -1 } else { [int]((Get-Date) - $w.Newest).TotalMinutes }
  $running = if (Test-Path -LiteralPath $pidFile) {
    $op = $null
    try { $op = [int](Get-Content -LiteralPath $pidFile -Raw).Trim() } catch { }
    if ($op -and (Get-Process -Id $op -ErrorAction SilentlyContinue)) { "yes pid=$op" } else { 'no (stale pid file)' }
  } else { 'no' }
  Write-Output "watcher    : $running"
  Write-Output "sessions   : $($w.Count) transcript files"
  Write-Output "newestWrite: $($w.Newest.ToString('yyyy-MM-dd HH:mm:ss'))  ($since min ago)"
  Write-Output "toolNow    : $tool"
  Write-Output "userIdle   : $([int]($idle/60)) min"
  Write-Output "verdict    : $(if ($tool -or $since -lt $QuietMinutes) {'busy'} else {'idle'})"
  if (Test-Path -LiteralPath $logFile) {
    Write-Output '--- recent log ---'
    Get-Content -LiteralPath $logFile -Tail 8
  }
  exit 0
}

if ($Detach) {
  if (Test-Path -LiteralPath $pidFile) {
    $op = $null
    try { $op = [int](Get-Content -LiteralPath $pidFile -Raw).Trim() } catch { }
    if ($op -and (Get-Process -Id $op -ErrorAction SilentlyContinue)) {
      Write-Output "already running pid=$op"
      exit 0
    }
  }
  $args = @('-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File',"`"$scriptPath`"")
  $args += @('-QuietMinutes',$QuietMinutes,'-UserIdleMinutes',$UserIdleMinutes,'-Grace',$Grace,'-MaxHours',$MaxHours,'-PollSeconds',$PollSeconds)
  if ($SessionRoot) { $args += @('-SessionRoot',$SessionRoot) }
  if ($DryRun) { $args += '-DryRun' }
  if ($IgnoreToolCalls) { $args += '-IgnoreToolCalls' }
  Start-Process -FilePath 'powershell.exe' -ArgumentList $args -WindowStyle Hidden | Out-Null
  # the watcher may finish instantly in rehearsal, so poll briefly for either the
  # pid file or a finished log entry before reporting failure
  $confirmed = $false
  for ($i = 0; $i -lt 12; $i++) {
    Start-Sleep -Milliseconds 500
    if (Test-Path -LiteralPath $pidFile) { $confirmed = $true; break }
    if (Test-Path -LiteralPath $logFile) {
      $tail = try { Get-Content -LiteralPath $logFile -Raw -ErrorAction Stop } catch { '' }
      if ($tail -and $tail -match 'NIGHTWATCH (START|EXIT)') { $confirmed = $true; break }
    }
  }
  if ($confirmed) {
    if (Test-Path -LiteralPath $pidFile) {
      Write-Output "watcher started pid=$((Get-Content -LiteralPath $pidFile -Raw).Trim())"
    } else {
      Write-Output 'watcher started and already finished (see log)'
    }
  } else {
    Write-Output "watcher launch not confirmed; check $logFile"
  }
  exit 0
}

# ---------------- main watch loop ----------------
$start = Get-Date
try { Set-Content -LiteralPath $pidFile -Value "$PID" -Encoding ASCII -ErrorAction Stop } catch { }

Log '============================================================'
Log "NIGHTWATCH START pid=$PID dryRun=$DryRun"
Log "quiet=${QuietMinutes}min userPresentWindow=${UserIdleMinutes}min grace=${Grace}s max=${MaxHours}h poll=${PollSeconds}s"

$lastActive = $start
$deadline   = $start.AddHours($MaxHours)
$lastBeat   = $start
$lastLoggedActive = $start

while ($true) {
  $now  = Get-Date
  $w    = Get-NewestTranscriptWrite
  $tool = Test-ToolRunning

  # any transcript write at/after our start counts as activity
  $busyByFile = ($w.Newest -ne [datetime]::MinValue) -and ($w.Newest -gt $lastActive)
  if ($busyByFile) { $lastActive = $w.Newest }

  $quiet = ($now - $lastActive).TotalSeconds / 60.0
  $busy  = $tool -or ($quiet -lt $QuietMinutes)

  if (($now - $lastBeat).TotalSeconds -ge 600 -or $lastActive -ne $lastLoggedActive) {
    Log ("state: tools=$tool sessions=$($w.Count) quiet=$([int]$quiet)min/$($QuietMinutes)min newest=$($w.Newest.ToString('HH:mm:ss')) deadline=$($deadline.ToString('HH:mm:ss'))")
    $lastBeat = $now
    $lastLoggedActive = $lastActive
  }

  if (-not $busy) {
    $userIdleSec = Get-UserIdleSeconds
    $userIdleMin = [int][Math]::Floor($userIdleSec / 60)

    if ($userIdleMin -lt $UserIdleMinutes) {
      Log "would shut down, but user is present (idle=${userIdleMin}min < ${UserIdleMinutes}min) -> keep waiting"
      $lastActive = $now
      Start-Sleep -Seconds $PollSeconds
      continue
    }

    Log "IDLE CONFIRMED quiet=$([int]$quiet)min userAway=${userIdleMin}min sessions=$($w.Count)"
    if ($DryRun) {
      Log "DRY RUN -> would execute: shutdown /s /f /t $Grace"
      Log 'dry run complete, exiting'
      break
    }
    Log "EXECUTING: shutdown /s /f /t $Grace"
    Log "CANCEL within ${Grace}s with:  shutdown /a"
    try {
      & shutdown.exe /s /f /t $Grace /c 'DSH nightwatch: all sessions finished'
      Log "shutdown issued exit=$LASTEXITCODE"
    } catch {
      Log "shutdown FAILED: $($_.Exception.Message)"
    }
    break
  }

  if ($now -ge $deadline) {
    Log "MAX $($MaxHours)h reached with activity still present -> give up, NO shutdown"
    break
  }

  Start-Sleep -Seconds $PollSeconds
}

Log "NIGHTWATCH EXIT pid=$PID elapsed=$([int]((Get-Date) - $start).TotalSeconds)s"
Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
