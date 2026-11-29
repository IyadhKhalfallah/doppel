<#
.SYNOPSIS
  Checks whether doppel's launcher approach works with the Claude Desktop
  installed on this PC. Run it once and send back the report.

.DESCRIPTION
  doppel for Windows plans to give each profile its own Claude window by
  starting the normal Claude app with its own data folder
  (--user-data-dir), instead of copying the app as on macOS. This script
  tests the three things that plan depends on:

    1. Can Claude be started with extra arguments, and does it keep its
       package identity (needed for Cowork and updates)?
    2. Does a second Claude stay open next to the normal one, or does it
       hand off to the running Claude and close?
    3. Does the data land in the folder we chose, or does MSIX redirect it?

  What it touches:
    - It only READS the Claude package and your normal Claude's processes.
    - It writes only under %USERPROFILE%\doppel-check (test data folders and
      the report). Test folders are deleted at the end unless you pass
      -KeepTestFolders.
    - It stops only the test Claude windows it started itself. It never
      stops your normal Claude.
    - It doesn't contact the network or read any sign-in data.

  Do NOT sign in to the test windows. Just look at them and answer the
  questions.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\check-windows.ps1

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\check-windows.ps1 -NonInteractive
#>
[CmdletBinding()]
param(
  # Seconds to wait after each launch before checking.
  [int]$WaitSeconds = 25,
  # Skip the yes/no questions (the report then has no "seen" answers).
  [switch]$NonInteractive,
  # Keep the test data folders for a closer look.
  [switch]$KeepTestFolders
)

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$CheckVersion = '0.1.0'
$Root = Join-Path $env:USERPROFILE 'doppel-check'
$Report = [ordered]@{ checkVersion = $CheckVersion; startedAt = (Get-Date).ToString('o') }
$Lines = New-Object System.Collections.Generic.List[string]

function Say([string]$m)  { Write-Host "==> $m" -ForegroundColor Cyan; $Lines.Add("==> $m") }
function Info([string]$m) { Write-Host "    $m"; $Lines.Add("    $m") }
function Good([string]$m) { Write-Host "  [ok]   $m" -ForegroundColor Green; $Lines.Add("  [ok]   $m") }
function Bad([string]$m)  { Write-Host "  [FAIL] $m" -ForegroundColor Red; $Lines.Add("  [FAIL] $m") }
function Meh([string]$m)  { Write-Host "  [?]    $m" -ForegroundColor Yellow; $Lines.Add("  [?]    $m") }

function Ask([string]$q) {
  if ($NonInteractive) { return 'skipped' }
  while ($true) {
    $a = (Read-Host "$q [y/n]").Trim().ToLower()
    if ($a -eq 'y' -or $a -eq 'yes') { $Lines.Add("    Q: $q -> yes"); return 'yes' }
    if ($a -eq 'n' -or $a -eq 'no')  { $Lines.Add("    Q: $q -> no");  return 'no' }
  }
}

function Save-Report {
  New-Item -ItemType Directory -Force -Path $Root | Out-Null
  $Report.finishedAt = (Get-Date).ToString('o')
  $Report | ConvertTo-Json -Depth 6 | Set-Content -Encoding UTF8 (Join-Path $Root 'report.json')
  $Lines | Set-Content -Encoding UTF8 (Join-Path $Root 'report.txt')
}

# ---------------------------------------------------------------------------
# Native helpers: package identity of a process, and launching a packaged
# app with arguments the way Windows itself does.
# ---------------------------------------------------------------------------
if (-not ('DoppelCheck.Native' -as [type])) {
  Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;

namespace DoppelCheck {
  [ComImport, Guid("2e941141-7f97-4756-ba1d-9decde894a3d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IApplicationActivationManager {
    [PreserveSig] int ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string appUserModelId,
                                          [MarshalAs(UnmanagedType.LPWStr)] string arguments,
                                          int options, out uint processId);
    [PreserveSig] int ActivateForFile(IntPtr a, IntPtr b, IntPtr c, out uint processId);
    [PreserveSig] int ActivateForProtocol(IntPtr a, out uint processId);
  }

  [ComImport, Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C")]
  class ApplicationActivationManager { }

  public static class Native {
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern int GetPackageFullName(IntPtr h, ref uint length, StringBuilder name);

    // "" = runs without package identity, "?" = could not tell.
    public static string PackageOf(int pid) {
      IntPtr h = OpenProcess(0x1000, false, pid); // PROCESS_QUERY_LIMITED_INFORMATION
      if (h == IntPtr.Zero) return "?";
      try {
        uint len = 0;
        int rc = GetPackageFullName(h, ref len, null);
        if (rc == 15700) return "";          // APPMODEL_ERROR_NO_PACKAGE
        if (rc != 122) return "?";           // expected ERROR_INSUFFICIENT_BUFFER
        StringBuilder sb = new StringBuilder((int)len);
        rc = GetPackageFullName(h, ref len, sb);
        return rc == 0 ? sb.ToString() : "?";
      } finally { CloseHandle(h); }
    }

    public static uint Activate(string aumid, string args) {
      IApplicationActivationManager m = (IApplicationActivationManager)new ApplicationActivationManager();
      uint pid;
      int hr = m.ActivateApplication(aumid, args, 0, out pid);
      if (hr != 0) Marshal.ThrowExceptionForHR(hr);
      return pid;
    }
  }
}
'@
}

# ---------------------------------------------------------------------------
# 1. The machine and the Claude package
# ---------------------------------------------------------------------------
Say "doppel Windows check $CheckVersion"
$os = Get-CimInstance Win32_OperatingSystem
$Report.machine = [ordered]@{
  os = $os.Caption; build = $os.BuildNumber; arch = $env:PROCESSOR_ARCHITECTURE
  powershell = $PSVersionTable.PSVersion.ToString(); edition = $PSVersionTable.PSEdition
}
Info "$($os.Caption) build $($os.BuildNumber), $env:PROCESSOR_ARCHITECTURE, PowerShell $($PSVersionTable.PSVersion)"

if ($PSVersionTable.PSEdition -ne 'Desktop') {
  try { Import-Module Appx -UseWindowsPowerShell -ErrorAction Stop 3>$null } catch { }
}

Say "Looking for Claude Desktop"
$pkg = Get-AppxPackage | Where-Object {
  $_.Name -eq 'Claude' -or ($_.Name -like '*Claude*' -and $_.Publisher -like '*Anthropic*')
} | Sort-Object { [version]$_.Version } -Descending | Select-Object -First 1

if (-not $pkg) {
  Bad "No Claude Desktop package found. Install Claude from claude.ai/download and run this again."
  $Report.verdict = 'no-claude'
  Save-Report
  exit 1
}

$install = $pkg.InstallLocation
$manifestPath = Join-Path $install 'AppxManifest.xml'
[xml]$manifest = Get-Content -Raw -LiteralPath $manifestPath
$app = $manifest.SelectSingleNode("//*[local-name()='Applications']/*[local-name()='Application']")
$appId = $app.GetAttribute('Id')
$exeRel = $app.GetAttribute('Executable')
$exe = Join-Path $install $exeRel
$exeName = Split-Path $exeRel -Leaf
$aumid = "$($pkg.PackageFamilyName)!$appId"
$aliases = @($manifest.SelectNodes("//*[local-name()='ExecutionAlias']") | ForEach-Object { $_.GetAttribute('Alias') })
$protocols = @($manifest.SelectNodes("//*[local-name()='Protocol']") | ForEach-Object { $_.GetAttribute('Name') })
$apps = @($manifest.SelectNodes("//*[local-name()='Applications']/*[local-name()='Application']")).Count

$Report.package = [ordered]@{
  name = $pkg.Name; version = $pkg.Version; arch = "$($pkg.Architecture)"
  familyName = $pkg.PackageFamilyName; installLocation = $install
  appId = $appId; executable = $exeRel; aumid = $aumid; applications = $apps
  executionAliases = $aliases; protocols = $protocols
  exeReadable = (Test-Path -LiteralPath $exe)
}
Good "Claude $($pkg.Version) ($($pkg.Architecture)), $($pkg.PackageFamilyName)"
Info "App: $aumid -> $exeRel"
Info "Execution aliases: $(if ($aliases.Count) { $aliases -join ', ' } else { 'none' })"
Info "Protocols: $(if ($protocols.Count) { $protocols -join ', ' } else { 'none' })"
if (Test-Path -LiteralPath $exe) { Good "The app's exe can be read from its install folder" }
else { Bad "The app's exe can't be read at $exe" }

# ---------------------------------------------------------------------------
# Process helpers
# ---------------------------------------------------------------------------
function Get-ClaudeProcs {
  # Every process of this Claude package (main and helpers).
  @(Get-CimInstance Win32_Process -Filter "Name='$exeName'" | Where-Object {
    ($_.ExecutablePath -and $_.ExecutablePath -like "$install*") -or
    ($_.CommandLine -and $_.CommandLine -like "*$install*")
  })
}
function Get-MainProcs([string]$dataDir) {
  # Main (browser) processes; helpers carry --type=.
  @(Get-ClaudeProcs | Where-Object {
    $_.CommandLine -and $_.CommandLine -notmatch '--type=' -and
    ($(if ($dataDir) { $_.CommandLine -like "*$dataDir*" } else { $_.CommandLine -notlike "*$Root*" }))
  })
}
function Stop-TestProcs([string]$dataDir) {
  # Only processes whose command line names this test's own folder.
  $mine = @(Get-ClaudeProcs | Where-Object { $_.CommandLine -and $_.CommandLine -like "*$dataDir*" })
  foreach ($p in $mine) { try { Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop } catch { } }
  Start-Sleep -Seconds 2
}
function Get-WindowInfo([int]$procId) {
  try {
    $gp = Get-Process -Id $procId -ErrorAction Stop
    [ordered]@{ hasWindow = ($gp.MainWindowHandle -ne [IntPtr]::Zero); title = $gp.MainWindowTitle }
  } catch { [ordered]@{ hasWindow = $false; title = '' } }
}

# ---------------------------------------------------------------------------
# 2. Make sure the normal Claude is running (so we test running side by side)
# ---------------------------------------------------------------------------
Say "Checking your normal Claude"
$normal = @(Get-MainProcs $null)
if ($normal.Count -eq 0) {
  Info "Your normal Claude isn't running. It needs to be, to test two at once."
  $go = 'yes'
  if (-not $NonInteractive) { $go = Ask "Start your normal Claude now?" }
  if ($go -eq 'no') {
    Bad "Stopped: the side-by-side test needs your normal Claude running."
    $Report.verdict = 'aborted'
    Save-Report
    exit 1
  }
  Start-Process "shell:AppsFolder\$aumid"
  Start-Sleep -Seconds $WaitSeconds
  $normal = @(Get-MainProcs $null)
}
if ($normal.Count -eq 0) { Bad "Your normal Claude still isn't running; continuing anyway." }
else {
  $np = $normal[0].ProcessId
  $Report.normal = [ordered]@{ pid = $np; package = [DoppelCheck.Native]::PackageOf($np); commandLine = $normal[0].CommandLine }
  Good "Normal Claude is running (pid $np)"
}
$normalPids = @($normal | ForEach-Object { $_.ProcessId })

# ---------------------------------------------------------------------------
# 3. Try each way of starting a second Claude with its own data folder
# ---------------------------------------------------------------------------
New-Item -ItemType Directory -Force -Path $Root | Out-Null
Get-ChildItem -LiteralPath $Root -Directory -Filter 'profile-*' -ErrorAction SilentlyContinue |
  ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force }

$localCache = Join-Path $env:LOCALAPPDATA "Packages\$($pkg.PackageFamilyName)\LocalCache"

function Launch([string]$method, [string]$dataDir, [string]$codeDir) {
  $arg = "--user-data-dir=`"$dataDir`""
  $old = $env:CLAUDE_CONFIG_DIR
  $env:CLAUDE_CONFIG_DIR = $codeDir
  try {
    switch ($method) {
      'activate' { [void][DoppelCheck.Native]::Activate($aumid, $arg) }
      'direct'   { Start-Process -FilePath $exe -ArgumentList $arg | Out-Null }
      'alias'    { Start-Process -FilePath (Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\$($aliases[0])") -ArgumentList $arg | Out-Null }
    }
  } finally { $env:CLAUDE_CONFIG_DIR = $old }
}

function Test-Method([string]$method, [string]$label) {
  $dataDir = Join-Path $Root "profile-$method"
  $codeDir = Join-Path $Root "profile-$method-code"
  New-Item -ItemType Directory -Force -Path $dataDir, $codeDir | Out-Null
  $r = [ordered]@{ method = $method; label = $label; dataDir = $dataDir }
  Say "Test: $label"
  try { Launch $method $dataDir $codeDir; $r.launched = $true }
  catch { $r.launched = $false; $r.error = $_.Exception.Message; Bad "Could not start it: $($_.Exception.Message)"; return $r }

  Info "Waiting $WaitSeconds s for it to settle..."
  Start-Sleep -Seconds $WaitSeconds

  $mine = @(Get-MainProcs $dataDir)
  $r.stayedOpen = ($mine.Count -gt 0)
  if ($r.stayedOpen) {
    $procId = $mine[0].ProcessId
    $r.pid = $procId
    $r.package = [DoppelCheck.Native]::PackageOf($procId)
    $r.commandLine = $mine[0].CommandLine
    $r.window = Get-WindowInfo $procId
    Good "It stayed open next to your normal Claude (pid $procId)"
    if ($r.package -eq '?') { Meh "Couldn't tell whether it has package identity" }
    elseif ($r.package) { Good "It runs with package identity ($($r.package))" }
    else { Bad "It runs WITHOUT package identity (Cowork and updates may not work)" }
    if ($r.window.hasWindow) { Good "It has a window: '$($r.window.title)'" } else { Meh "No main window found yet" }
  } else {
    Bad "No test Claude is running: it closed, or handed off to your normal Claude"
  }

  $files = @(Get-ChildItem -LiteralPath $dataDir -Force -ErrorAction SilentlyContinue)
  $r.dataFiles = $files.Count
  $r.dataMarkers = @('Local State', 'Preferences', 'config.json' | Where-Object { Test-Path -LiteralPath (Join-Path $dataDir $_) })
  if ($files.Count -gt 0) { Good "It wrote $($files.Count) item(s) into our data folder ($($r.dataMarkers -join ', '))" }
  else { Bad "Nothing was written to our data folder" }

  $redirected = @()
  if (Test-Path -LiteralPath $localCache) {
    $redirected = @(Get-ChildItem -LiteralPath $localCache -Directory -Recurse -Depth 8 -Filter "profile-$method" -ErrorAction SilentlyContinue |
      ForEach-Object { $_.FullName })
  }
  $r.redirectedTo = $redirected
  if ($redirected.Count) { Bad "MSIX redirected the folder to: $($redirected -join '; ')" } else { Good "No redirected copy under the package's LocalCache" }

  $stillNormal = @(Get-MainProcs $null | Where-Object { $normalPids -contains $_.ProcessId })
  $r.normalStillRunning = ($stillNormal.Count -gt 0 -or $normalPids.Count -eq 0)
  if ($r.normalStillRunning) { Good "Your normal Claude is still running" } else { Bad "Your normal Claude is no longer running" }

  $r.seenNewWindow = Ask "Do you see a NEW Claude window (sign-in screen) besides your normal one?"
  if ($r.seenNewWindow -eq 'yes') {
    $r.seenSignInSeparate = Ask "Does the new window ask you to sign in, while your normal Claude stays signed in?"
  }

  Stop-TestProcs $dataDir
  $left = @(Get-MainProcs $dataDir)
  if ($left.Count) { Meh "The test window is still open; please close it by hand." } else { Info "Closed the test window." }
  return $r
}

$methods = New-Object System.Collections.Generic.List[object]
$methods.Add((Test-Method 'activate' 'start it the way Windows does, with arguments (ApplicationActivationManager)'))
if (Test-Path -LiteralPath $exe) { $methods.Add((Test-Method 'direct' "start the exe directly ($exeRel)")) }
if ($aliases.Count -and (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\$($aliases[0])"))) {
  $methods.Add((Test-Method 'alias' "start the execution alias ($($aliases[0]))"))
}
$Report.methods = $methods

# ---------------------------------------------------------------------------
# 4. Two profiles at once, with the best method
# ---------------------------------------------------------------------------
$works = @($methods | Where-Object { $_.stayedOpen -and $_.dataFiles -gt 0 -and $_.normalStillRunning -and @($_.redirectedTo).Count -eq 0 })
$best = $works | Where-Object { $_.package -and $_.package -ne '?' } | Select-Object -First 1
if (-not $best) { $best = $works | Select-Object -First 1 }

if ($best) {
  Say "Test: two profiles at once ($($best.method))"
  $a = Join-Path $Root 'profile-pair-a'; $b = Join-Path $Root 'profile-pair-b'
  New-Item -ItemType Directory -Force -Path $a, $b | Out-Null
  Launch $best.method $a (Join-Path $Root 'profile-pair-a-code')
  Start-Sleep -Seconds 5
  Launch $best.method $b (Join-Path $Root 'profile-pair-b-code')
  Start-Sleep -Seconds $WaitSeconds
  $pa = @(Get-MainProcs $a).Count -gt 0; $pb = @(Get-MainProcs $b).Count -gt 0
  $pair = [ordered]@{ method = $best.method; aOpen = $pa; bOpen = $pb }
  if ($pa -and $pb) { Good "Both stayed open, alongside your normal Claude" } else { Bad "Only $(@($pa, $pb | Where-Object { $_ }).Count) of 2 stayed open" }
  $pair.seenThreeWindows = Ask "Do you now see THREE Claude windows (normal + two test ones)?"
  $pair.taskbarGrouped = Ask "Are they all stacked under ONE Claude icon in the taskbar?"
  Stop-TestProcs $a; Stop-TestProcs $b
  $Report.pair = $pair
}

# ---------------------------------------------------------------------------
# 5. Verdict
# ---------------------------------------------------------------------------
Say "Result"
if ($best -and $best.package -and $best.package -ne '?') {
  $Report.verdict = 'launcher-works'
  Good "The launcher plan works with '$($best.method)', keeping package identity."
} elseif ($best) {
  $Report.verdict = 'launcher-works-no-identity'
  Meh "A second Claude works with '$($best.method)', but without package identity. Cowork may not work in profiles."
} else {
  $Report.verdict = 'launcher-fails'
  Bad "No method gave a separate second Claude. doppel would need a re-packaged copy instead."
}

if (-not $KeepTestFolders) {
  Get-ChildItem -LiteralPath $Root -Directory -Filter 'profile-*' -ErrorAction SilentlyContinue |
    ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop } catch { Meh "Couldn't delete $($_.FullName)" } }
}
Save-Report
Info ""
Info "Report saved to $Root\report.txt and report.json. Please send report.json back."
