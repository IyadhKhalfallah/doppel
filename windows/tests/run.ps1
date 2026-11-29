<#
  Integration tests for doppel for Windows.

  Runs doppel.ps1 against a stand-in Claude (a tiny program that records its
  arguments and CLAUDE_CONFIG_DIR) in a throwaway folder, so it needs neither
  Claude Desktop nor a real Start menu. Checks that the stand-in's "normal
  Claude" folders stay byte-for-byte unchanged.

    powershell -NoProfile -ExecutionPolicy Bypass -File windows\tests\run.ps1
#>
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$Doppel = Join-Path (Split-Path -Parent $Here) 'doppel.ps1'
$WinPS = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$T = Join-Path ([IO.Path]::GetTempPath()) ('doppel-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $T | Out-Null

$script:Pass = 0; $script:Fail = 0
function Check([string]$name, [bool]$cond, [string]$detail = '') {
  if ($cond) { $script:Pass++; Write-Host "  ok    $name" -ForegroundColor Green }
  else {
    $script:Fail++; Write-Host "  FAIL  $name" -ForegroundColor Red
    if ($detail) { ($detail.Trim() -split "`n") | Select-Object -First 15 | ForEach-Object { Write-Host "        $_" } }
  }
}
function Section([string]$s) { Write-Host ""; Write-Host "== $s" -ForegroundColor Cyan }

# Runs doppel; output (stdout+stderr) in $Out, exit code in $Code.
function D {
  $ErrorActionPreference = 'Continue'
  $o = & $WinPS -NoProfile -ExecutionPolicy Bypass -File $Doppel @args 2>&1 | ForEach-Object { "$_" }
  $script:Code = $LASTEXITCODE
  $script:Out = ($o -join "`n")
}
# Runs doppel with stdin redirected (as from a script), so it can't prompt.
function DNoTty {
  $ErrorActionPreference = 'Continue'
  $o = '' | & $WinPS -NoProfile -ExecutionPolicy Bypass -File $Doppel @args 2>&1 | ForEach-Object { "$_" }
  $script:Code = $LASTEXITCODE
  $script:Out = ($o -join "`n")
}
# Runs doppel and parses its stdout as JSON into $J.
function DJ {
  $ErrorActionPreference = 'Continue'
  $o = & $WinPS -NoProfile -ExecutionPolicy Bypass -File $Doppel @args 2> "$T\dj-stderr.txt"
  $script:Code = $LASTEXITCODE
  $script:Out = ($o -join "`n")
  try { $script:J = $script:Out | ConvertFrom-Json } catch { $script:J = $null }
  if (-not $script:J) { $script:Out += "`n[exit $($script:Code), stderr] " + (Get-Content -Raw -LiteralPath "$T\dj-stderr.txt" -ErrorAction SilentlyContinue) }
}
# The profiles in the last JSON output ($null-safe).
function JProfiles { if ($script:J -and ($script:J.PSObject.Properties.Name -contains 'profiles')) { return @($script:J.profiles) } else { return @() } }

# --- Sandbox ----------------------------------------------------------------
$env:DOPPEL_HOME = "$T\home"
$env:DOPPEL_DATA_ROOT = "$T\local"
$env:DOPPEL_CODE_ROOT = "$T\user"
$env:DOPPEL_SHORTCUT_DIR = "$T\startmenu"
$env:DOPPEL_DESKTOP_DIR = "$T\desktop"
$env:DOPPEL_BACKUP_DIR = "$T\backups"
$env:DOPPEL_DEFAULT_DATA_DIR = "$T\local\Claude-Data\claude_test"
$env:DOPPEL_DEFAULT_CODE_DIR = "$T\user\.claude"
$env:DOPPEL_CLAUDE_EXE = "$T\fake\Claude.exe"
$env:DOPPEL_CLAUDE_LOGO = "$T\logo.png"
$env:DOPPEL_CLAUDE_VERSION = '9.9.9'
$env:DOPPEL_ASSUME_YES = '1'
$env:DOPPEL_FAKE_RECORD = "$T\record.txt"
$env:DOPPEL_LAUNCHER_ERRORS = "$T\launcher-errors.txt"
$env:DOPPEL_FAKE_SLEEP = '0'
Remove-Item Env:\CLAUDE_CONFIG_DIR -ErrorAction SilentlyContinue

# The stand-in Claude.
New-Item -ItemType Directory -Force -Path "$T\fake" | Out-Null
Add-Type -OutputType WindowsApplication -OutputAssembly "$T\fake\Claude.exe" -TypeDefinition @'
using System; using System.IO; using System.Text; using System.Threading;
static class FakeClaude {
  static void Main(string[] args) {
    StringBuilder sb = new StringBuilder();
    sb.AppendLine("CMDLINE=" + Environment.CommandLine);
    foreach (string a in args) sb.AppendLine("ARG=" + a);
    string c = Environment.GetEnvironmentVariable("CLAUDE_CONFIG_DIR");
    sb.AppendLine("CLAUDE_CONFIG_DIR=" + (c == null ? "<unset>" : c));
    string rec = Environment.GetEnvironmentVariable("DOPPEL_FAKE_RECORD");
    if (!String.IsNullOrEmpty(rec)) File.WriteAllText(rec, sb.ToString(), new UTF8Encoding(false));
    int s;
    if (Int32.TryParse(Environment.GetEnvironmentVariable("DOPPEL_FAKE_SLEEP"), out s)) Thread.Sleep(s * 1000);
  }
}
'@

# A stand-in logo.
Add-Type -AssemblyName System.Drawing
$bmp = New-Object Drawing.Bitmap 256, 256
$g = [Drawing.Graphics]::FromImage($bmp); $g.Clear([Drawing.Color]::FromArgb(255, 217, 119, 87)); $g.Dispose()
$bmp.Save("$T\logo.png", [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()

# The stand-in "normal Claude" folders.
$DefData = $env:DOPPEL_DEFAULT_DATA_DIR; $DefCode = $env:DOPPEL_DEFAULT_CODE_DIR
New-Item -ItemType Directory -Force -Path "$DefData\claude-code-sessions\acct", "$DefData\vm_bundles", $DefCode | Out-Null
Set-Content -LiteralPath "$DefData\Local State" -Value '{"normal":true}'
Set-Content -LiteralPath "$DefData\claude-code-sessions\acct\s1.json" -Value '{"id":"s1"}'
Set-Content -LiteralPath "$DefData\claude-code-sessions\acct\s2.json" -Value '{"id":"s2"}'
Set-Content -LiteralPath "$DefData\git-worktrees.json" -Value '{"wt":1}'
Set-Content -LiteralPath "$DefData\vm_bundles\big.bin" -Value 'big'
Set-Content -LiteralPath "$DefCode\settings.json" -Value '{"normal":true}'

# Relative paths and hashes of every file in the stand-in normal Claude
# folders (relative, so 8.3 and long spellings of the temp path compare equal).
function Snapshot {
  $lines = @()
  foreach ($root in $DefData, $DefCode) {
    foreach ($f in [IO.Directory]::GetFiles($root, '*', [IO.SearchOption]::AllDirectories)) {
      $lines += ([IO.Path]::GetFileName($root) + '\' + $f.Substring($root.Length).TrimStart('\') + ' ' + (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash)
    }
  }
  return (($lines | Sort-Object) -join "`n")
}
$Before = Snapshot
function SnapDiff { return ((Compare-Object ($Before -split "`n") ((Snapshot) -split "`n") | ForEach-Object { "$($_.SideIndicator) $($_.InputObject)" }) -join "`n") }

function Read-Record {
  for ($i = 0; $i -lt 60; $i++) {
    if (Test-Path -LiteralPath $env:DOPPEL_FAKE_RECORD) {
      try { $t = [IO.File]::ReadAllText($env:DOPPEL_FAKE_RECORD, [Text.Encoding]::UTF8); if ($t -match 'CLAUDE_CONFIG_DIR=') { return $t } } catch { }
    }
    Start-Sleep -Milliseconds 250
  }
  return ''
}
function Clear-Record { Remove-Item -LiteralPath $env:DOPPEL_FAKE_RECORD -Force -ErrorAction SilentlyContinue }
function Stop-Fakes {
  Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path -eq $env:DOPPEL_CLAUDE_EXE } | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Milliseconds 500
}
function Read-Lnk([string]$p) { $l = (New-Object -ComObject WScript.Shell).CreateShortcut($p); return $l }

try {
  # --------------------------------------------------------------------------
  Section 'basics'
  D version
  Check 'version prints' ($Code -eq 0 -and $Out -match 'doppel \d+\.\d+\.\d+ \(Windows\)') $Out
  D help
  Check 'help prints usage' ($Code -eq 0 -and $Out -match 'doppel create <name>') $Out
  D frobnicate
  Check 'unknown command fails' ($Code -ne 0 -and $Out -match 'Unknown command') $Out
  DJ list --json
  Check 'list --json with no profiles' ($Code -eq 0 -and $J -and $J.platform -eq 'windows' -and @(JProfiles).Count -eq 0 -and $J.claude.version -eq '9.9.9') $Out

  # --------------------------------------------------------------------------
  Section 'create'
  D create work
  Check 'create work' ($Code -eq 0) $Out
  $conf = "$T\home\profiles\work.conf"
  Check 'profile file written' (Test-Path -LiteralPath $conf)
  $c = Get-Content -LiteralPath $conf -Raw
  Check 'profile has its own data folder' ($c -match [regex]::Escape("DATA_DIR=$T\local\Claude-Work")) $c
  Check 'profile has its own code folder' ($c -match [regex]::Escape("CODE_DIR=$T\user\.claude-work") -and $c -match 'SHARE_CODE=0') $c
  Check 'data and code folders exist' ((Test-Path "$T\local\Claude-Work") -and (Test-Path "$T\user\.claude-work"))
  $lnkPath = "$T\startmenu\Claude Work.lnk"
  Check 'Start menu shortcut exists' (Test-Path -LiteralPath $lnkPath)
  $lnk = Read-Lnk $lnkPath
  Check 'shortcut runs the launcher with the profile file' ($lnk.TargetPath -eq "$T\home\bin\doppel-launch.exe" -and $lnk.Arguments -eq "`"$conf`"") "$($lnk.TargetPath) $($lnk.Arguments)"
  Check 'launcher was built' (Test-Path "$T\home\bin\doppel-launch.exe")
  $ico = @(Get-ChildItem "$T\home\icons" -Filter 'work-*.ico')
  Check 'one icon file' ($ico.Count -eq 1)
  if ($ico.Count -eq 1) {
    $b = [IO.File]::ReadAllBytes($ico[0].FullName)
    Check 'icon is a 6-size .ico' ($b[0] -eq 0 -and $b[1] -eq 0 -and $b[2] -eq 1 -and $b[3] -eq 0 -and $b[4] -eq 6)
    Check 'shortcut uses the icon' ($lnk.IconLocation -like "$($ico[0].FullName),0") $lnk.IconLocation
  }
  Check 'no desktop shortcut by default' (-not (Test-Path "$T\desktop\Claude Work.lnk"))

  D create work
  Check 'duplicate profile refused' ($Code -ne 0 -and $Out -match 'already exists') $Out
  foreach ($bad in 'Work', 'default', '-x', 'a_b', 'x/y', ('a' * 32)) {
    D create $bad
    Check "bad name '$bad' refused" ($Code -ne 0) $Out
  }
  D create other --name Claude
  Check "name 'Claude' refused" ($Code -ne 0 -and $Out -match 'other than your normal') $Out
  D create other --name 'Claude Work'
  Check 'same display name refused' ($Code -ne 0 -and $Out -match 'already called') $Out
  D create other --name 'a:b'
  Check 'invalid file-name characters refused' ($Code -ne 0) $Out
  D create other --share-code-dir --code-dir "$T\x"
  Check '--share-code-dir with --code-dir refused' ($Code -ne 0 -and $Out -match "can't be used together") $Out
  D create other --color mauve
  Check 'unknown colour refused' ($Code -ne 0 -and $Out -match 'Unknown colour') $Out
  D create other --label ABC
  Check 'long label refused' ($Code -ne 0 -and $Out -match 'up to 2') $Out

  Section 'safety: never use the normal Claude folders'
  $unsafe = @($DefData, "$DefData\sub", "$T\local\Claude-Data", $DefCode, "$DefCode\x", $env:USERPROFILE, $env:LOCALAPPDATA, $env:APPDATA, 'C:\', "$T\local", "$T\home")
  $k = 0
  foreach ($u in $unsafe) {
    $k++
    D create "unsafe$k" --data-dir $u
    Check "data folder $u refused" ($Code -ne 0 -and $Out -match 'Refusing') $Out
  }
  D create unsafec --code-dir $DefCode
  Check 'code folder = normal ~/.claude refused' ($Code -ne 0 -and $Out -match 'Refusing') $Out
  D create dupdata --data-dir "$T\local\Claude-Work"
  Check 'data folder of another profile refused' ($Code -ne 0 -and $Out -match 'already uses') $Out
  Check 'refused creates left no profile files' (@(Get-ChildItem "$T\home\profiles" -Filter '*.conf').Count -eq 1)

  # --------------------------------------------------------------------------
  Section 'open'
  Clear-Record
  $env:CLAUDE_CONFIG_DIR = 'C:\from-the-parent'
  D open work
  Remove-Item Env:\CLAUDE_CONFIG_DIR
  $r = Read-Record
  Check 'open starts Claude' ($Code -eq 0 -and $r) "$Out`n$r"
  Check 'Claude gets --user-data-dir' ($r -match [regex]::Escape("ARG=--user-data-dir=$T\local\Claude-Work")) $r
  Check 'Claude gets CLAUDE_CONFIG_DIR' ($r -match [regex]::Escape("CLAUDE_CONFIG_DIR=$T\user\.claude-work")) $r

  Clear-Record
  & "$T\home\bin\doppel-launch.exe" "$conf" --extra 'two words'
  $r = Read-Record
  Check 'launcher passes extra arguments' ($r -match '(?m)^ARG=--extra\r?$' -and $r -match '(?m)^ARG=two words\r?$') $r

  Remove-Item -LiteralPath $env:DOPPEL_LAUNCHER_ERRORS -ErrorAction SilentlyContinue
  & "$T\home\bin\doppel-launch.exe" "$T\home\profiles\nope.conf"
  Start-Sleep -Seconds 2
  $le = if (Test-Path $env:DOPPEL_LAUNCHER_ERRORS) { Get-Content -Raw $env:DOPPEL_LAUNCHER_ERRORS } else { '' }
  Check 'launcher explains a removed profile' ($le -match 'no longer exists') $le

  Section 'running detection'
  Clear-Record
  $env:DOPPEL_FAKE_SLEEP = '25'
  D open work
  $env:DOPPEL_FAKE_SLEEP = '0'
  $null = Read-Record
  DJ list --json
  $w = @(JProfiles) | Where-Object { $_.name -eq 'work' }
  Check 'list shows it running' ($w -and $w.running -eq $true -and $J.claude.running -eq $false) $Out
  D remove work
  Check "remove refused while running" ($Code -ne 0 -and $Out -match 'is running') $Out
  D copy-sessions default work
  Check "copy-sessions refused while target runs" ($Code -ne 0 -and $Out -match 'is running') $Out
  Stop-Fakes
  DJ list --json
  $w = @(JProfiles) | Where-Object { $_.name -eq 'work' }
  Check 'list shows it stopped' ($w -and $w.running -eq $false -and $w.installed -eq $true) $Out

  # --------------------------------------------------------------------------
  Section 'share'
  D share work on
  Check 'share on' ($Code -eq 0) $Out
  Check 'profile now shares' ((Get-Content -Raw $conf) -match 'SHARE_CODE=1')
  Clear-Record
  $env:CLAUDE_CONFIG_DIR = 'C:\from-the-parent'
  D open work
  Remove-Item Env:\CLAUDE_CONFIG_DIR
  $r = Read-Record
  Check 'shared profile gets no CLAUDE_CONFIG_DIR' ($r -match 'CLAUDE_CONFIG_DIR=<unset>') $r
  D share work off
  Check 'share off' ($Code -eq 0 -and (Get-Content -Raw $conf) -match 'SHARE_CODE=0') $Out
  Clear-Record; D open work; $r = Read-Record
  Check 'own CLAUDE_CONFIG_DIR again' ($r -match [regex]::Escape("CLAUDE_CONFIG_DIR=$T\user\.claude-work")) $r
  D share work maybe
  Check 'share needs on|off' ($Code -ne 0) $Out

  Section 'code'
  New-Item -ItemType Directory -Force -Path "$T\bin" | Out-Null
  [IO.File]::WriteAllText("$T\bin\claude.cmd", "@echo CFG=[%CLAUDE_CONFIG_DIR%] ARGS=[%*]`r`n")
  $oldPath = $env:PATH; $env:PATH = "$T\bin;$env:PATH"
  D code work --version
  Check 'code runs claude with the profile folder' ($Out -match [regex]::Escape("CFG=[$T\user\.claude-work]") -and $Out -match 'ARGS=\[--version\]') $Out
  $env:PATH = $oldPath

  # --------------------------------------------------------------------------
  Section 'style'
  $old = (Get-ChildItem "$T\home\icons" -Filter 'work-*.ico')[0].FullName
  D style work --color blue --label XY
  Check 'style' ($Code -eq 0 -and (Get-Content -Raw $conf) -match 'COLOR=blue' -and (Get-Content -Raw $conf) -match 'LABEL=XY') $Out
  $new = @(Get-ChildItem "$T\home\icons" -Filter 'work-*.ico')
  Check 'style makes a new icon and removes the old one' ($new.Count -eq 1 -and $new[0].FullName -ne $old)
  Check 'shortcut follows the new icon' ((Read-Lnk $lnkPath).IconLocation -like "$($new[0].FullName),0")
  D style work --color none
  Check 'style none' ($Code -eq 0 -and (Get-Content -Raw $conf) -match 'COLOR=none') $Out
  D style work
  Check 'style needs an option' ($Code -ne 0) $Out

  # --------------------------------------------------------------------------
  Section 'copy-sessions'
  New-Item -ItemType Directory -Force -Path "$T\local\Claude-Work\claude-code-sessions\acct" | Out-Null
  Set-Content -LiteralPath "$T\local\Claude-Work\claude-code-sessions\acct\s1.json" -Value '{"id":"mine"}'
  D copy-sessions default work --with-worktrees
  Check 'copy-sessions' ($Code -eq 0 -and $Out -match 'Copied 1 new file') $Out
  Check 'new session copied' (Test-Path "$T\local\Claude-Work\claude-code-sessions\acct\s2.json")
  Check 'existing session kept' ((Get-Content -Raw "$T\local\Claude-Work\claude-code-sessions\acct\s1.json") -match 'mine')
  Check 'backup of the old list' (@(Get-ChildItem "$T\local\Claude-Work" -Directory -Filter 'claude-code-sessions.bak-*').Count -eq 1)
  Check 'git-worktrees.json copied' (Test-Path "$T\local\Claude-Work\git-worktrees.json")
  D copy-sessions work default
  Check 'never writes to the normal Claude' ($Code -ne 0 -and $Out -match 'never writes') $Out
  D copy-sessions work work
  Check 'same source and target refused' ($Code -ne 0) $Out

  Section 'create with spaces, accents and options'
  $odd = "$T\with space\Donn$([char]0xE9)es"
  D create client-a --name "Claude Soci$([char]0xE9)t$([char]0xE9) A" --data-dir $odd --share-code-dir --copy-sessions-from default --desktop --color teal
  Check 'create client-a' ($Code -eq 0) $Out
  $ca = "$T\startmenu\Claude Soci$([char]0xE9)t$([char]0xE9) A.lnk"
  Check 'accented shortcut name' (Test-Path -LiteralPath $ca)
  Check 'desktop shortcut' (Test-Path -LiteralPath "$T\desktop\Claude Soci$([char]0xE9)t$([char]0xE9) A.lnk")
  Check 'sessions copied at create' (Test-Path -LiteralPath "$odd\claude-code-sessions\acct\s1.json")
  Clear-Record; D open client-a; $r = Read-Record
  Check 'odd data folder passed intact' ($r -match [regex]::Escape("ARG=--user-data-dir=$odd")) $r
  Check 'shared code folder: no CLAUDE_CONFIG_DIR' ($r -match 'CLAUDE_CONFIG_DIR=<unset>') $r
  D list
  Check 'list shows both' ($Code -eq 0 -and $Out -match '(?m)^work' -and $Out -match '(?m)^client-a') $Out
  DJ list --json
  Check 'list --json has both, picks different colours' (@(JProfiles).Count -eq 2 -and (@(JProfiles) | Where-Object name -eq 'client-a').color -eq 'teal') $Out

  # --------------------------------------------------------------------------
  Section 'backup'
  D backup default
  Check 'backup default' ($Code -eq 0) $Out
  $bk = @(Get-ChildItem "$T\backups" -Directory -Filter 'default-*')
  Check 'backup has the data' ($bk.Count -eq 1 -and (Test-Path "$($bk[0].FullName)\claude-code-sessions\acct\s1.json"))
  Check 'backup skips vm_bundles' ($bk.Count -eq 1 -and -not (Test-Path "$($bk[0].FullName)\vm_bundles"))
  D backup work
  Check 'backup work' ($Code -eq 0 -and @(Get-ChildItem "$T\backups" -Directory -Filter 'work-*').Count -eq 1) $Out

  # --------------------------------------------------------------------------
  Section 'doctor'
  DJ doctor --json
  Check 'doctor: no problems' ($Code -eq 0 -and $J -and $J.problems -eq 0) $Out
  Remove-Item -LiteralPath $lnkPath
  DJ doctor --json
  $w = @(JProfiles) | Where-Object { $_.name -eq 'work' }
  Check 'doctor sees a missing shortcut' ($Code -ne 0 -and $J -and $J.problems -ge 1 -and $w.needs_rebuild -eq $true) $Out
  D doctor
  Check 'doctor (text) suggests --fix' ($Code -ne 0 -and $Out -match 'doctor --fix') $Out
  DJ doctor --fix --json
  Check 'doctor --fix repairs it' ($Code -eq 0 -and $J -and $J.problems -eq 0 -and @($J.fixed) -contains 'work' -and (Test-Path -LiteralPath $lnkPath)) $Out
  Remove-Item -LiteralPath "$T\home\bin\doppel-launch.exe"
  D doctor --fix
  Check 'doctor --fix rebuilds the launcher' ($Code -eq 0 -and (Test-Path "$T\home\bin\doppel-launch.exe")) $Out
  Set-Content -LiteralPath "$T\home\profiles\broken.conf" -Value 'NAME=wrong'
  DJ doctor --json
  Check 'doctor reports a damaged profile' ($Code -ne 0 -and (@(JProfiles) | Where-Object name -eq 'broken')) $Out
  Remove-Item -LiteralPath "$T\home\profiles\broken.conf"

  Section 'rebuild'
  D rebuild --all
  Check 'rebuild --all' ($Code -eq 0 -and (Test-Path -LiteralPath $lnkPath) -and (Test-Path -LiteralPath $ca)) $Out
  D rebuild nope
  Check 'rebuild unknown profile fails' ($Code -ne 0 -and $Out -match "No profile named") $Out

  # --------------------------------------------------------------------------
  Section 'safety: parents, links and overlaps'
  $confCount = @(Get-ChildItem "$T\home\profiles" -Filter '*.conf').Count
  D create p1 --data-dir $T
  Check 'a folder holding doppel/Claude folders is refused' ($Code -ne 0 -and $Out -match 'Refusing') $Out
  D create p2 --data-dir "$T\user"
  Check "the folder holding the normal .claude is refused" ($Code -ne 0 -and $Out -match 'Refusing') $Out
  New-Item -ItemType Junction -Path "$T\cw" -Target $DefData | Out-Null
  D create p3 --data-dir "$T\cw\x"
  Check 'a junction into the normal data folder is refused' ($Code -ne 0 -and $Out -match 'inside your normal Claude') $Out
  D create p4 --data-dir "$T\local\Claude-Work\inner"
  Check "a folder inside another profile's data is refused" ($Code -ne 0 -and $Out -match 'overlaps') $Out
  D create p5 --data-dir "$T\user\.claude-work"
  Check "another profile's code folder as data is refused" ($Code -ne 0 -and $Out -match 'overlaps') $Out
  D create p6 --data-dir "$T\p6" --code-dir "$T\p6\code"
  Check 'code folder inside the data folder is refused' ($Code -ne 0 -and $Out -match 'separate') $Out
  D create p7 --data-dir '\\?\C:\doppel-x'
  Check '\\?\ paths are refused' ($Code -ne 0 -and $Out -match 'normal path') $Out
  Check 'none of them made a profile' (@(Get-ChildItem "$T\home\profiles" -Filter '*.conf').Count -eq $confCount)

  Section 'purge never follows links'
  New-Item -ItemType Directory -Force -Path "$T\precious" | Out-Null
  Set-Content -LiteralPath "$T\precious\keep.txt" -Value 'keep me'
  D create linky
  New-Item -ItemType Junction -Path "$T\user\.claude-linky\skills" -Target "$T\precious" | Out-Null
  New-Item -ItemType Junction -Path "$T\local\Claude-Linky\elsewhere" -Target "$T\precious" | Out-Null
  D remove linky --purge
  Check 'purge removed the profile folders' ($Code -eq 0 -and -not (Test-Path "$T\user\.claude-linky") -and -not (Test-Path "$T\local\Claude-Linky")) $Out
  Check "purge left the junctions' target alone" (Test-Path -LiteralPath "$T\precious\keep.txt")

  Section 'purge only deletes folders doppel made'
  New-Item -ItemType Directory -Force -Path "$T\adopted" | Out-Null
  Set-Content -LiteralPath "$T\adopted\Local State" -Value '{}'
  D create adopt --data-dir "$T\adopted"
  Check 'adopting an existing data folder' ($Code -eq 0 -and $Out -match 'reused') $Out
  D remove adopt --purge
  Check "purge keeps a folder doppel didn't make" ($Code -eq 0 -and (Test-Path -LiteralPath "$T\adopted\Local State") -and $Out -match 'Keeping') $Out

  Section 'a non-empty folder needs a yes'
  New-Item -ItemType Directory -Force -Path "$T\stuff" | Out-Null
  Set-Content -LiteralPath "$T\stuff\notes.txt" -Value 'mine'
  $env:DOPPEL_ASSUME_YES = '0'
  DNoTty create stuff --data-dir "$T\stuff"
  $env:DOPPEL_ASSUME_YES = '1'
  Check 'using a non-empty non-Claude folder asks first' ($Code -ne 0 -and $Out -match "doesn't look like a Claude data folder") $Out

  Section 'icons of profiles with similar names'
  D create client
  D create client-b
  $cb = @(Get-ChildItem "$T\home\icons" -Filter 'client-b-*.ico')
  D style client --color red
  Check "styling 'client' keeps client-b's icon" ($cb.Count -eq 1 -and (Test-Path -LiteralPath $cb[0].FullName))
  D remove client
  Check "removing 'client' keeps client-b's icon" ($cb.Count -eq 1 -and (Test-Path -LiteralPath $cb[0].FullName))
  D remove client-b --purge

  Section 'share off brings back a custom code folder'
  D create custom --code-dir "$T\custom-code"
  D share custom on
  D share custom off
  Check 'custom code folder kept' ((Get-Content -Raw "$T\home\profiles\custom.conf") -match [regex]::Escape("CODE_DIR=$T\custom-code")) (Get-Content -Raw "$T\home\profiles\custom.conf")
  Clear-Record; D open custom; $r = Read-Record
  Check 'and used again' ($r -match [regex]::Escape("CLAUDE_CONFIG_DIR=$T\custom-code")) $r
  D remove custom --purge
  Check 'purge removes the custom code folder doppel made' ($Code -eq 0 -and -not (Test-Path "$T\custom-code")) $Out

  Section 'the launcher refuses an edited profile'
  [IO.File]::WriteAllLines("$T\home\profiles\evil.conf", [string[]]@('NAME=evil', 'DISPLAY=Claude Evil', "DATA_DIR=$DefData", 'SHARE_CODE=1'))
  Clear-Record; Remove-Item -LiteralPath $env:DOPPEL_LAUNCHER_ERRORS -ErrorAction SilentlyContinue
  & "$T\home\bin\doppel-launch.exe" "$T\home\profiles\evil.conf"
  Start-Sleep -Seconds 3
  $le = if (Test-Path $env:DOPPEL_LAUNCHER_ERRORS) { Get-Content -Raw $env:DOPPEL_LAUNCHER_ERRORS } else { '' }
  Check 'launcher refuses the normal data folder' ($le -match "won't open" -and -not (Test-Path $env:DOPPEL_FAKE_RECORD)) $le
  DJ doctor --json
  Check 'doctor flags it' ($Code -ne 0 -and (@(JProfiles) | Where-Object name -eq 'evil')) $Out
  D doctor --fix
  Check "doctor --fix doesn't touch the normal data folder" ((Snapshot) -eq $Before) ((SnapDiff) + "`n" + $Out)
  Remove-Item -LiteralPath "$T\home\profiles\evil.conf"

  Section 'foreign shortcuts are left alone'
  Remove-Item -LiteralPath $lnkPath
  $fl = (New-Object -ComObject WScript.Shell).CreateShortcut($lnkPath); $fl.TargetPath = "$env:SystemRoot\notepad.exe"; $fl.Save()
  D rebuild work
  Check 'rebuild leaves a foreign shortcut' ((Read-Lnk $lnkPath).TargetPath -like '*notepad.exe' -and $Out -match "isn't a doppel shortcut") $Out
  Remove-Item -LiteralPath $lnkPath
  D rebuild work
  Check 'rebuild restores ours' ((Read-Lnk $lnkPath).TargetPath -like '*doppel-launch.exe') $Out

  # --------------------------------------------------------------------------
  Section 'remove'
  D remove work
  Check 'remove work' ($Code -eq 0) $Out
  Check 'shortcut and profile gone' (-not (Test-Path -LiteralPath $lnkPath) -and -not (Test-Path $conf))
  Check 'data kept without --purge' (Test-Path "$T\local\Claude-Work")
  Check 'icon removed' (@(Get-ChildItem "$T\home\icons" -Filter 'work-*.ico').Count -eq 0)
  D remove client-a --purge
  Check 'remove --purge' ($Code -eq 0 -and -not (Test-Path -LiteralPath $odd) -and -not (Test-Path -LiteralPath $ca)) $Out
  Check 'desktop shortcut removed' (-not (Test-Path -LiteralPath "$T\desktop\Claude Soci$([char]0xE9)t$([char]0xE9) A.lnk"))
  Check 'shared ~/.claude kept by --purge' (Test-Path -LiteralPath $DefCode)
  D remove nope
  Check 'remove unknown profile fails' ($Code -ne 0) $Out

  Section 'doctor with one profile and no launcher'
  D create solo
  Remove-Item -LiteralPath "$T\home\bin\doppel-launch.exe"
  DJ doctor --json
  Check 'doctor reports it instead of crashing' ($J -and $J.problems -ge 1) $Out
  D remove solo --purge

  Section 'confirmation without a terminal'
  $env:DOPPEL_ASSUME_YES = '0'
  DNoTty create again
  DNoTty remove again
  Check 'remove asks for -y when it cannot prompt' ($Code -ne 0 -and $Out -match '-y') $Out
  DNoTty remove again -y
  Check 'remove -y works' ($Code -eq 0) $Out
  $env:DOPPEL_ASSUME_YES = '1'

  # --------------------------------------------------------------------------
  Section 'your normal Claude'
  Check "normal Claude's folders are byte-for-byte unchanged" ((Snapshot) -eq $Before) (SnapDiff)
} finally {
  Stop-Fakes
  Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "$script:Pass passed, $script:Fail failed"
if ($script:Fail -gt 0) { exit 1 }
exit 0
