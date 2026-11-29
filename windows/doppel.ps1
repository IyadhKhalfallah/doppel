<#
  doppel for Windows: run several Claude Desktop accounts side by side.

  On Windows, Claude Desktop is an MSIX package. A second Claude started with
  its own --user-data-dir runs next to your normal one, keeps the package's
  identity (updates, Cowork) and keeps its own login. So a doppel profile is
  not a copy of the app: it is a Start menu shortcut to a small launcher that
  starts the installed Claude with the profile's folders.

  Your normal Claude's install and data folder are only ever READ.

  Unofficial. Not affiliated with or endorsed by Anthropic.
  https://github.com/IyadhKhalfallah/doppel  (MIT License)

  Written for the Windows PowerShell 5.1 that ships with Windows. From
  PowerShell 7 it re-runs itself there (5.1 can compile the launcher).
#>

if ($PSVersionTable.PSEdition -eq 'Core') {
  $winps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  & $winps -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath @args
  exit $LASTEXITCODE
}

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$DoppelVersion = '0.1.0'
$LauncherVersion = '0.1.1.0'   # bump when the launcher source changes
$ScriptArgs = @($args)

# ---------------------------------------------------------------------------
# Paths (overridable for tests)
# ---------------------------------------------------------------------------
function EnvOr([string]$name, [string]$default) {
  $v = [Environment]::GetEnvironmentVariable($name)
  if ($v) { return $v } else { return $default }
}

$DoppelHome   = EnvOr 'DOPPEL_HOME' (Join-Path $env:APPDATA 'doppel')
$ProfilesDir  = Join-Path $DoppelHome 'profiles'
$BinDir       = Join-Path $DoppelHome 'bin'
$IconsDir     = Join-Path $DoppelHome 'icons'
$Launcher     = Join-Path $BinDir 'doppel-launch.exe'
$DataRoot     = EnvOr 'DOPPEL_DATA_ROOT' $env:LOCALAPPDATA
$CodeRoot     = EnvOr 'DOPPEL_CODE_ROOT' $env:USERPROFILE
$ShortcutDir  = EnvOr 'DOPPEL_SHORTCUT_DIR' ([Environment]::GetFolderPath('Programs'))
$DesktopDir   = EnvOr 'DOPPEL_DESKTOP_DIR' ([Environment]::GetFolderPath('DesktopDirectory'))
$BackupRoot   = EnvOr 'DOPPEL_BACKUP_DIR' (Join-Path $env:USERPROFILE 'doppel-backups')
$DefaultCodeDir = EnvOr 'DOPPEL_DEFAULT_CODE_DIR' (Join-Path $env:USERPROFILE '.claude')
$SessionsSubdir = 'claude-code-sessions'
$AssumeYes    = (EnvOr 'DOPPEL_ASSUME_YES' '0') -eq '1'

$Palette = [ordered]@{
  indigo = '4F46E5'; blue = '2563EB'; teal = '0D9488'; green = '16A34A'; orange = 'EA580C'
  pink = 'DB2777'; purple = '9333EA'; red = 'DC2626'; gray = '52525B'
}
# Picked automatically. Red looks like a notification badge and orange vanishes
# against Claude's icon, so those are opt-in only.
$AutoPalette = @('indigo', 'blue', 'teal', 'green', 'purple', 'pink')

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------
function Say([string]$m)  { Write-Host "==> $m" -ForegroundColor Cyan }
function Info([string]$m) { Write-Host "    $m" }
function Ok([string]$m)   { Write-Host "  " -NoNewline; Write-Host "[ok]" -ForegroundColor Green -NoNewline; Write-Host " $m" }
function Bad([string]$m)  { Write-Host "  " -NoNewline; Write-Host "[x]" -ForegroundColor Red -NoNewline; Write-Host "  $m" }
function Meh([string]$m)  { Write-Host "  " -NoNewline; Write-Host "[!]" -ForegroundColor Yellow -NoNewline; Write-Host "  $m" }
function Warn([string]$m) { [Console]::Error.WriteLine("warning: $m") }
function Die([string]$m)  { throw (New-Object System.Exception ("DOPPEL:" + $m)) }

function Confirm-Action([string]$q) {
  if ($script:AssumeYes) { return $true }
  if ([Console]::IsInputRedirected) { Die "$q Add -y to confirm without a prompt." }
  $a = Read-Host "$q [y/N]"
  return ($a -match '^(?i)y(es)?$')
}

function Out-Json($obj) { [Console]::Out.WriteLine(($obj | ConvertTo-Json -Depth 8 -Compress)) }

# ---------------------------------------------------------------------------
# Native helpers (in memory): command-line splitting.
# ---------------------------------------------------------------------------
if (-not ('DoppelNative.Cmd' -as [type]) -or -not ([DoppelNative.Cmd].GetMethod('FinalPath'))) {
  Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace DoppelNative {
  public static class Cmd {
    [DllImport("shell32.dll", SetLastError = true)]
    static extern IntPtr CommandLineToArgvW([MarshalAs(UnmanagedType.LPWStr)] string cmd, out int count);
    [DllImport("kernel32.dll")]
    static extern IntPtr LocalFree(IntPtr p);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern uint GetFinalPathNameByHandleW(IntPtr h, System.Text.StringBuilder path, uint size, uint flags);
    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr h);

    // The real path of an existing file or folder: links, junctions, subst
    // drives and 8.3 short names resolved. null if it can't be opened.
    public static string FinalPath(string path) {
      IntPtr h = CreateFileW(path, 0, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero);  // OPEN_EXISTING, BACKUP_SEMANTICS
      if (h == new IntPtr(-1)) return null;
      try {
        System.Text.StringBuilder sb = new System.Text.StringBuilder(1024);
        uint n = GetFinalPathNameByHandleW(h, sb, 1024, 0);
        if (n == 0 || n >= 1024) return null;
        string s = sb.ToString();
        if (s.StartsWith(@"\\?\UNC\")) return @"\\" + s.Substring(8);
        if (s.StartsWith(@"\\?\")) return s.Substring(4);
        return s;
      } finally { CloseHandle(h); }
    }

    public static string[] Split(string cmd) {
      if (String.IsNullOrEmpty(cmd)) return new string[0];
      int n;
      IntPtr p = CommandLineToArgvW(cmd, out n);
      if (p == IntPtr.Zero) return new string[0];
      try {
        string[] r = new string[n];
        for (int i = 0; i < n; i++) r[i] = Marshal.PtrToStringUni(Marshal.ReadIntPtr(p, i * IntPtr.Size));
        return r;
      } finally { LocalFree(p); }
    }
  }
}
'@
}

# ---------------------------------------------------------------------------
# Small utilities
# ---------------------------------------------------------------------------
# Absolute path, trailing '\' removed, and resolved through the nearest
# existing folder (links, junctions, subst drives, 8.3 names), so different
# spellings of one folder compare equal. Doesn't require the path to exist.
$script:NormCache = @{}
function NormPath([string]$p) {
  if ([string]::IsNullOrWhiteSpace($p)) { Die "Empty path." }
  if ($script:NormCache.ContainsKey($p)) { return $script:NormCache[$p] }
  if ($p.StartsWith('\\?\') -or $p.StartsWith('\\.\')) { Die "Write $p as a normal path (C:\...)." }
  $q = $p
  if (-not [IO.Path]::IsPathRooted($q)) { $q = Join-Path (Get-Location).ProviderPath $q }
  $f = [IO.Path]::GetFullPath($q)
  while ($f.Length -gt 3 -and $f.EndsWith('\')) { $f = $f.Substring(0, $f.Length - 1) }
  $cur = $f; $rest = @()
  while ($cur -and -not (Test-Path -LiteralPath $cur)) {
    $rest = @(Split-Path $cur -Leaf) + $rest
    $cur = Split-Path $cur
  }
  if ($cur) {
    $real = [DoppelNative.Cmd]::FinalPath($cur)
    if ($real) {
      $f = $real
      foreach ($r in $rest) { $f = Join-Path $f $r }
      while ($f.Length -gt 3 -and $f.EndsWith('\')) { $f = $f.Substring(0, $f.Length - 1) }
    }
  }
  $script:NormCache[$p] = $f
  return $f
}
function SamePath([string]$a, [string]$b) { return [string]::Equals((NormPath $a), (NormPath $b), [StringComparison]::OrdinalIgnoreCase) }
function IsInside([string]$p, [string]$dir) {
  $p = NormPath $p; $dir = NormPath $dir
  if ([string]::Equals($p, $dir, [StringComparison]::OrdinalIgnoreCase)) { return $true }
  $prefix = $dir; if (-not $prefix.EndsWith('\')) { $prefix += '\' }
  return $p.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
}

function Capitalize([string]$s) { if ($s.Length -eq 0) { return $s }; return $s.Substring(0, 1).ToUpper() + $s.Substring(1) }
function TitleCase([string]$s) { return (($s -split '-') | Where-Object { $_ } | ForEach-Object { Capitalize $_ }) -join ' ' }
function DefaultLabel([string]$name) {
  $w = @(($name -split '-') | Where-Object { $_ })
  return (($w | Select-Object -First 2 | ForEach-Object { $_.Substring(0, 1) }) -join '').ToUpper()
}
function DefaultColor([string]$name) {
  $sum = 0; foreach ($ch in $name.ToCharArray()) { $sum = ($sum * 31 + [int]$ch) % 1000003 }
  return $AutoPalette[$sum % $AutoPalette.Count]
}
function ValidColor([string]$c) { return ($c -eq 'none' -or $Palette.Contains($c)) }
function ValidLabel([string]$l) { return ($l -cmatch '^[A-Za-z0-9]{0,2}$') }
function ValidProfileName([string]$n) { return ($n -cmatch '^[a-z0-9][a-z0-9-]{0,30}$' -and $n -ne 'default') }
function Timestamp { return (Get-Date).ToString('yyyyMMdd-HHmmss') }
function Q([string]$s) { return '"' + $s + '"' }
function IconDesc([string]$color, [string]$label) {
  if ($color -eq 'none') { return "Claude's own" }
  if ($label) { return "$color badge '$label'" }
  return "$color badge"
}

# ---------------------------------------------------------------------------
# Claude Desktop (the MSIX package)
# ---------------------------------------------------------------------------
$script:ClaudeInfo = $null
function Get-Claude {
  if ($script:ClaudeInfo) { return $script:ClaudeInfo }
  $c = [ordered]@{
    installed = $false; version = ''; exe = ''; exeRel = 'app\Claude.exe'; installDir = ''
    family = 'Claude_pzs8sxrjxfjjc'; aumid = ''; dataDir = ''; dataCandidates = @(); logos = @()
  }
  $fake = $env:DOPPEL_CLAUDE_EXE
  if ($fake) {
    # Tests: a stand-in exe instead of the real package.
    $c.installed = (Test-Path -LiteralPath $fake)
    $c.version = EnvOr 'DOPPEL_CLAUDE_VERSION' 'test'
    $c.exe = $fake; $c.installDir = Split-Path $fake; $c.family = 'Claude_test'
    $c.dataCandidates = @((Join-Path $DataRoot 'Claude-Data\claude_test'))
    if ($env:DOPPEL_CLAUDE_LOGO) { $c.logos = @($env:DOPPEL_CLAUDE_LOGO) }
  } else {
    $pkg = $null
    try {
      $pkg = @(Get-AppxPackage -Name 'Claude' -ErrorAction Stop | Where-Object { $_.Publisher -like '*Anthropic*' } |
        Sort-Object { [version]$_.Version } -Descending) | Select-Object -First 1
    } catch { $pkg = $null }
    if ($pkg) {
      $c.installed = $true
      $c.version = "$($pkg.Version)"
      $c.installDir = $pkg.InstallLocation
      $c.family = $pkg.PackageFamilyName
      try {
        [xml]$m = Get-Content -Raw -LiteralPath (Join-Path $pkg.InstallLocation 'AppxManifest.xml')
        $app = $m.SelectSingleNode("//*[local-name()='Applications']/*[local-name()='Application'][@Id='Claude']")
        if (-not $app) { $app = $m.SelectSingleNode("//*[local-name()='Applications']/*[local-name()='Application']") }
        $c.exeRel = $app.GetAttribute('Executable')
        $c.aumid = "$($pkg.PackageFamilyName)!$($app.GetAttribute('Id'))"
        $ve = $app.SelectSingleNode("*[local-name()='VisualElements']")
        if ($ve) {
          foreach ($attr in 'Square44x44Logo', 'Square150x150Logo') {
            $rel = $ve.GetAttribute($attr)
            if ($rel) {
              $dir = Join-Path $pkg.InstallLocation (Split-Path $rel)
              $base = [IO.Path]::GetFileNameWithoutExtension($rel)
              if (Test-Path -LiteralPath $dir) {
                $c.logos += @(Get-ChildItem -LiteralPath $dir -Filter "$base*.png" -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
              }
            }
          }
        }
      } catch { }
      $c.exe = Join-Path $pkg.InstallLocation $c.exeRel
    }
    $c.dataCandidates = @(
      (Join-Path $env:LOCALAPPDATA ("Claude-Data\" + $c.family.ToLower())),
      (Join-Path $env:LOCALAPPDATA ("Packages\" + $c.family + "\LocalCache\Roaming\Claude")),
      (Join-Path $env:APPDATA 'Claude')
    )
  }
  $c.dataDir = $c.dataCandidates[0]
  foreach ($d in $c.dataCandidates) { if (Test-Path -LiteralPath (Join-Path $d 'Local State')) { $c.dataDir = $d; break } }
  if ($env:DOPPEL_DEFAULT_DATA_DIR) { $c.dataDir = $env:DOPPEL_DEFAULT_DATA_DIR; $c.dataCandidates = @($c.dataCandidates) + $env:DOPPEL_DEFAULT_DATA_DIR }
  $script:ClaudeInfo = $c
  return $c
}

function Require-Claude {
  $c = Get-Claude
  if (-not $c.installed) { Die "Claude Desktop isn't installed for this Windows user. Install it from https://claude.ai/download first." }
  return $c
}

# ---------------------------------------------------------------------------
# Safety: refuse paths that belong to your normal Claude or are far too broad.
# ---------------------------------------------------------------------------
# Folders a profile folder may be neither inside of nor contain. The real
# locations are always on the list, whatever the test overrides say.
function Get-ProtectedPaths {
  $c = Get-Claude
  $l = @($DefaultCodeDir, (Join-Path $env:USERPROFILE '.claude'),
    (Join-Path $DataRoot 'Claude-Data'), (Join-Path $env:LOCALAPPDATA 'Claude-Data'), (Join-Path $env:APPDATA 'Claude'),
    (Join-Path $env:LOCALAPPDATA ("Packages\" + $c.family)), (Join-Path $env:LOCALAPPDATA 'Packages\Claude_pzs8sxrjxfjjc'),
    (Join-Path $env:ProgramFiles 'WindowsApps'), $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:SystemRoot) +
    @($c.dataCandidates) + @($c.dataDir)
  if ($c.installDir) { $l += $c.installDir }
  return @($l | Where-Object { $_ })
}
# Folders far too broad to be a profile folder (or to contain one's parent).
function Get-BroadPaths {
  return @($env:USERPROFILE, $env:APPDATA, $env:LOCALAPPDATA, (Join-Path $env:LOCALAPPDATA 'Programs'),
    (Join-Path $env:LOCALAPPDATA 'Packages'), (Join-Path $env:LOCALAPPDATA 'Microsoft'), (Join-Path $env:LOCALAPPDATA 'Temp'),
    [Environment]::GetFolderPath('MyDocuments'), [Environment]::GetFolderPath('DesktopDirectory'),
    (Join-Path $env:USERPROFILE 'Downloads'), $env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial,
    $DataRoot, $CodeRoot, $ShortcutDir, $DesktopDir, $DoppelHome, $BackupRoot) | Where-Object { $_ }
}

function Assert-SafeTarget([string]$p, [string]$what) {
  $n = NormPath $p
  if ($n.StartsWith('\\')) { Die "Refusing to use $n as ${what}: network folders aren't supported." }
  if ($n.Length -le 3) { Die "Refusing to use $n as ${what}: it is a whole drive." }
  foreach ($f in (Get-ProtectedPaths)) {
    if (IsInside $n $f) { Die "Refusing to use $n as ${what}: it is inside your normal Claude's folders ($f)." }
    if (IsInside $f $n) { Die "Refusing to use $n as ${what}: it contains your normal Claude's folders ($f)." }
  }
  foreach ($f in (Get-BroadPaths)) {
    if (IsInside $f $n) { Die "Refusing to use $n as ${what}: it is far too broad (it contains $f)." }
  }
}

# Every profile folder doppel creates gets this marker; --purge deletes only
# folders that carry it, so it never deletes a folder doppel didn't make.
$MarkerName = '.doppel-profile'
function Add-Marker([string]$dir, [string]$name) {
  $m = Join-Path $dir $MarkerName
  if (-not (Test-Path -LiteralPath $m)) { [IO.File]::WriteAllText($m, "$name`r`n") }
}
function Test-Marker([string]$dir, [string]$name) {
  $m = Join-Path $dir $MarkerName
  if (-not (Test-Path -LiteralPath $m)) { return $false }
  return (([IO.File]::ReadAllText($m)).Trim() -eq $name)
}
function Test-EmptyDir([string]$dir) {
  return (@(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne $MarkerName }).Count -eq 0)
}
# Creates a profile folder (marked when doppel makes it or finds it empty).
function New-ProfileDir([string]$dir, [string]$name, [string]$what) {
  Assert-SafeTarget $dir $what
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null; Add-Marker $dir $name }
  elseif (Test-EmptyDir $dir) { Add-Marker $dir $name }
}

function Test-ReparsePoint([string]$p) {
  $i = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
  return ($null -ne $i -and ($i.Attributes -band [IO.FileAttributes]::ReparsePoint))
}

# Deletes a folder tree. Links and junctions inside it are removed as links:
# never followed, so their targets stay as they are.
function Remove-Tree([string]$dir) {
  foreach ($i in (New-Object IO.DirectoryInfo $dir).GetFileSystemInfos()) {
    if ($i.Attributes -band [IO.FileAttributes]::ReparsePoint) {
      if ($i -is [IO.DirectoryInfo]) { [IO.Directory]::Delete($i.FullName, $false) } else { $i.Attributes = 'Normal'; $i.Delete() }
    } elseif ($i -is [IO.DirectoryInfo]) {
      Remove-Tree $i.FullName
    } else {
      if ($i.Attributes -band [IO.FileAttributes]::ReadOnly) { $i.Attributes = 'Normal' }
      $i.Delete()
    }
  }
  [IO.Directory]::Delete($dir, $false)
}

# Can a profile folder be purged? 'absent', 'ok', or a reason it can't.
function Get-PurgeState([string]$dir, [string]$name, [string]$what) {
  if (-not (Test-Path -LiteralPath $dir)) { return 'absent' }
  Assert-SafeTarget $dir $what
  if (Test-ReparsePoint $dir) { return "it is a link or junction" }
  if (-not (Test-Marker $dir $name)) { return "doppel didn't create it" }
  return 'ok'
}

# ---------------------------------------------------------------------------
# Profile storage: one KEY=value file per profile, parsed line by line.
# The launcher reads the same file at every start.
# ---------------------------------------------------------------------------
$ProfileKeys = @('NAME', 'DISPLAY', 'DATA_DIR', 'CODE_DIR', 'SHARE_CODE', 'COLOR', 'LABEL', 'DESKTOP', 'ICON', 'CLAUDE_FAMILY', 'CLAUDE_EXE')

function ProfileFile([string]$n) { return (Join-Path $ProfilesDir "$n.conf") }
function ProfileExists([string]$n) { return (Test-Path -LiteralPath (ProfileFile $n)) }

function Read-Profile([string]$n) {
  $f = ProfileFile $n
  if (-not (Test-Path -LiteralPath $f)) { Die "No profile named '$n'. Run 'doppel list' to see your profiles." }
  $p = [ordered]@{}
  foreach ($line in [IO.File]::ReadAllLines($f)) {
    if ($line.StartsWith('#') -or $line.IndexOf('=') -lt 1) { continue }
    $k = $line.Substring(0, $line.IndexOf('=')); $v = $line.Substring($line.IndexOf('=') + 1)
    if ($ProfileKeys -contains $k) { $p[$k] = $v }
  }
  foreach ($k in 'NAME', 'DISPLAY', 'DATA_DIR') { if (-not $p.Contains($k) -or -not $p[$k]) { Die "Profile file $f is damaged (no $k)." } }
  if ($p.NAME -ne $n) { Die "Profile file $f is damaged (name mismatch)." }
  if (-not $p.Contains('SHARE_CODE')) { $p.SHARE_CODE = '0' }
  if (-not $p.Contains('CODE_DIR') -or -not $p.CODE_DIR) { $p.CODE_DIR = Join-Path $CodeRoot ".claude-$n" }
  if (-not $p.Contains('COLOR') -or -not (ValidColor $p.COLOR)) { $p.COLOR = DefaultColor $n }
  if (-not $p.Contains('LABEL') -or -not (ValidLabel $p.LABEL)) { $p.LABEL = DefaultLabel $n }
  if (-not $p.Contains('DESKTOP')) { $p.DESKTOP = '0' }
  foreach ($k in 'ICON', 'CLAUDE_FAMILY', 'CLAUDE_EXE') { if (-not $p.Contains($k)) { $p[$k] = '' } }
  return $p
}

function Write-Profile($p) {
  New-Item -ItemType Directory -Force -Path $ProfilesDir | Out-Null
  $lines = @('# doppel profile. Change it with doppel commands, not by hand.')
  foreach ($k in $ProfileKeys) {
    $v = [string]$p[$k]
    if ($v -match "[\r\n]") { Die "Values can't contain line breaks." }
    $lines += "$k=$v"
  }
  $f = ProfileFile $p.NAME
  [IO.File]::WriteAllLines("$f.tmp", [string[]]$lines, (New-Object Text.UTF8Encoding $false))
  Move-Item -LiteralPath "$f.tmp" -Destination $f -Force
}

function Get-ProfileNames {
  if (-not (Test-Path -LiteralPath $ProfilesDir)) { return @() }
  return @(Get-ChildItem -LiteralPath $ProfilesDir -Filter '*.conf' -File | ForEach-Object { $_.BaseName } |
    Where-Object { ValidProfileName $_ } | Sort-Object)
}

# The Claude Code folder the profile actually uses.
function EffectiveCodeDir($p) { if ($p.SHARE_CODE -eq '1') { return $DefaultCodeDir } else { return $p.CODE_DIR } }

# No two profiles' folders may be the same or nested (purging one would
# delete the other's), and a profile's data and code folders must be apart.
function Assert-NoOverlap([string]$name, [string]$data, [string]$code) {
  $mine = @($data); if ($code) { $mine += $code }
  if ($code -and ((IsInside $data $code) -or (IsInside $code $data))) { Die "The data folder and the Claude Code folder must be separate folders, not one inside the other." }
  foreach ($n in (Get-ProfileNames)) {
    if ($n -eq $name) { continue }
    $o = $null
    try { $o = Read-Profile $n } catch { continue }
    $theirs = @($o.DATA_DIR); if ($o.SHARE_CODE -ne '1') { $theirs += $o.CODE_DIR }
    foreach ($a in $mine) { foreach ($b in $theirs) {
      if ((IsInside $a $b) -or (IsInside $b $a)) { Die "Profile '$n' already uses $b, which overlaps $a." }
    } }
  }
}

function ShortcutPath($p) { return (Join-Path $ShortcutDir ($p.DISPLAY + '.lnk')) }
function DesktopShortcutPath($p) { return (Join-Path $DesktopDir ($p.DISPLAY + '.lnk')) }

# ---------------------------------------------------------------------------
# Processes: which Claude is running from which data folder.
# ---------------------------------------------------------------------------
$script:Procs = $null
function Get-Procs([switch]$Refresh) {
  if ($Refresh -or $null -eq $script:Procs) {
    $script:ProcsFailed = $false
    $all = @()
    try { $all = @(Get-CimInstance Win32_Process -ErrorAction Stop) } catch { $script:ProcsFailed = $true }
    $script:Procs = @($all | Where-Object { $_.CommandLine } |
      ForEach-Object {
        $argv = [DoppelNative.Cmd]::Split($_.CommandLine)
        $udd = $null; $isHelper = $false
        foreach ($a in $argv) {
          if ($a -like '--user-data-dir=*') { $udd = $a.Substring(16) }
          if ($a -like '--type=*') { $isHelper = $true }
        }
        [pscustomobject]@{ Id = $_.ProcessId; Path = $_.ExecutablePath; Name = $_.Name; UserDataDir = $udd; Helper = $isHelper }
      })
  }
  return $script:Procs
}
function Test-ProfileRunning([string]$dataDir) {
  foreach ($p in (Get-Procs)) {
    if ($p.UserDataDir -and -not $p.Helper) {
      try { if (SamePath $p.UserDataDir $dataDir) { return $true } } catch { }
    }
  }
  return $false
}
function Test-DefaultRunning {
  $c = Get-Claude
  if (-not $c.installed) { return $false }
  foreach ($p in (Get-Procs)) {
    if ($p.Helper -or $p.UserDataDir) { continue }
    if ($p.Path -and ((SamePath $p.Path $c.exe) -or ($c.installDir -and (IsInside $p.Path $c.installDir) -and $p.Name -ieq (Split-Path $c.exe -Leaf)))) { return $true }
  }
  return $false
}
$script:ProcsFailed = $false
function Require-Quit([string]$dataDir, [string]$label, [switch]$IsDefault) {
  $null = Get-Procs
  if ($script:ProcsFailed) { Die "Couldn't read the Windows process list to check whether $label is running. Quit it, check that WMI works (Get-CimInstance Win32_Process), and try again." }
  $running = $false
  if ($IsDefault) { $running = Test-DefaultRunning } else { $running = Test-ProfileRunning $dataDir }
  if ($running) { Die "$label is running. Quit it from its tray icon (right-click, Quit; closing the window is not enough), then try again." }
}

# ---------------------------------------------------------------------------
# The launcher: a tiny Windows program, compiled here, that every profile
# shortcut runs. It reads the profile file and starts Claude with
# --user-data-dir and (unless shared) CLAUDE_CONFIG_DIR.
# ---------------------------------------------------------------------------
$LauncherSource = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;

[assembly: AssemblyTitle("doppel launcher")]
[assembly: AssemblyProduct("doppel")]
[assembly: AssemblyDescription("Starts Claude Desktop with a doppel profile's folders")]
[assembly: AssemblyVersion("__VERSION__")]
[assembly: AssemblyFileVersion("__VERSION__")]

namespace DoppelLauncher {
  static class Program {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int MessageBoxW(IntPtr hwnd, string text, string caption, uint type);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern int GetPackagesByPackageFamily(string family, ref uint count, IntPtr[] fullNames, ref uint bufferLength, char[] buffer);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern int GetPackagePathByFullName(string fullName, ref uint length, StringBuilder path);

    static int Fail(string msg) {
      // Tests: write the message to a file instead of showing a dialog.
      string log = Environment.GetEnvironmentVariable("DOPPEL_LAUNCHER_ERRORS");
      if (!String.IsNullOrEmpty(log)) {
        try { File.AppendAllText(log, msg.Replace("\n", " ") + Environment.NewLine); } catch { }
        return 1;
      }
      MessageBoxW(IntPtr.Zero, msg, "doppel", 0x10);
      return 1;
    }

    static Dictionary<string, string> ReadConf(string path) {
      Dictionary<string, string> d = new Dictionary<string, string>();
      foreach (string line in File.ReadAllLines(path)) {
        if (line.StartsWith("#")) continue;
        int i = line.IndexOf('=');
        if (i < 1) continue;
        d[line.Substring(0, i)] = line.Substring(i + 1);
      }
      return d;
    }

    static string Get(Dictionary<string, string> d, string k, string def) {
      string v;
      return (d.TryGetValue(k, out v) && v.Length > 0) ? v : def;
    }

    // Standard Windows quoting (CommandLineToArgvW rules).
    static string Quote(string a) {
      if (a.Length > 0 && a.IndexOfAny(new char[] { ' ', '\t', '"' }) < 0) return a;
      StringBuilder sb = new StringBuilder("\"");
      int bs = 0;
      foreach (char c in a) {
        if (c == '\\') { bs++; continue; }
        if (c == '"') { sb.Append('\\', bs * 2 + 1); sb.Append('"'); }
        else { sb.Append('\\', bs); sb.Append(c); }
        bs = 0;
      }
      sb.Append('\\', bs * 2);
      sb.Append('"');
      return sb.ToString();
    }

    // The installed Claude, found by its package family so it survives updates.
    static string FromPackage(string family, string rel) {
      try {
        uint count = 0, len = 0;
        int rc = GetPackagesByPackageFamily(family, ref count, null, ref len, null);
        if (rc != 122 || count == 0) return null;
        IntPtr[] ptrs = new IntPtr[count];
        char[] buf = new char[len];
        if (GetPackagesByPackageFamily(family, ref count, ptrs, ref len, buf) != 0) return null;
        string best = null; Version bestVer = null;
        foreach (string full in new string(buf).Split('\0')) {
          if (full.Length == 0) continue;
          uint pl = 0;
          GetPackagePathByFullName(full, ref pl, null);
          if (pl == 0) continue;
          StringBuilder sb = new StringBuilder((int)pl);
          if (GetPackagePathByFullName(full, ref pl, sb) != 0) continue;
          string exe = Path.Combine(sb.ToString(), rel);
          if (!File.Exists(exe)) continue;
          Version v = new Version(0, 0);
          string[] parts = full.Split('_');
          if (parts.Length > 1) { try { v = new Version(parts[1]); } catch { } }
          if (best == null || v > bestVer) { best = exe; bestVer = v; }
        }
        return best;
      } catch { return null; }
    }

    static string Norm(string p) {
      string f = Path.GetFullPath(p);
      while (f.Length > 3 && f.EndsWith("\\")) f = f.Substring(0, f.Length - 1);
      return f;
    }
    static bool Inside(string p, string dir) {
      if (String.Equals(p, dir, StringComparison.OrdinalIgnoreCase)) return true;
      string pre = dir.EndsWith("\\") ? dir : dir + "\\";
      return p.StartsWith(pre, StringComparison.OrdinalIgnoreCase);
    }
    // Why a profile folder is unsafe (it is, or holds, the normal Claude's
    // folders), or null. doppel checks this too; this catches edited files.
    static string Unsafe(string path, string family) {
      string p;
      try { p = Norm(path); } catch { return "it isn't a valid path"; }
      if (p.Length <= 3) return "it is a whole drive";
      string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
      string roaming = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
      string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
      List<string> prot = new List<string>();
      prot.Add(Path.Combine(local, "Claude-Data"));
      prot.Add(Path.Combine(roaming, "Claude"));
      prot.Add(Path.Combine(local, "Packages\\" + family));
      prot.Add(Path.Combine(home, ".claude"));
      foreach (string v in new string[] { "DOPPEL_DEFAULT_DATA_DIR", "DOPPEL_DEFAULT_CODE_DIR" }) {
        string e = Environment.GetEnvironmentVariable(v);
        if (!String.IsNullOrEmpty(e)) prot.Add(e);
      }
      foreach (string raw in prot) {
        string d;
        try { d = Norm(raw); } catch { continue; }
        if (Inside(p, d) || Inside(d, p)) return "it is or contains your normal Claude's folder " + d;
      }
      foreach (string b in new string[] { home, local, roaming }) {
        if (Inside(b, p)) return "it is far too broad";
      }
      return null;
    }

    static void MakeProfileDir(string dir, string name) {
      if (Directory.Exists(dir)) return;
      try {
        Directory.CreateDirectory(dir);
        File.WriteAllText(Path.Combine(dir, ".doppel-profile"), name + "\r\n");
      } catch { }
    }

    static string FindClaude(Dictionary<string, string> conf) {
      string test = Environment.GetEnvironmentVariable("DOPPEL_CLAUDE_EXE");
      if (!String.IsNullOrEmpty(test)) return File.Exists(test) ? test : null;
      string exe = FromPackage(Get(conf, "CLAUDE_FAMILY", "Claude_pzs8sxrjxfjjc"), Get(conf, "CLAUDE_EXE", "app\\Claude.exe"));
      if (exe != null) return exe;
      string alias = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                                  "Microsoft\\WindowsApps\\claude-desktop.exe");
      return File.Exists(alias) ? alias : null;
    }

    [STAThread]
    static int Main(string[] args) {
      if (args.Length < 1)
        return Fail("This is doppel's launcher. Open a profile from its shortcut, or run: doppel open <name>");
      string confPath = args[0];
      if (!File.Exists(confPath))
        return Fail("This doppel profile no longer exists:\n" + confPath + "\n\nRun 'doppel list' to see your profiles.");
      Dictionary<string, string> conf;
      try { conf = ReadConf(confPath); } catch (Exception e) { return Fail("Couldn't read " + confPath + ":\n" + e.Message); }
      string data = Get(conf, "DATA_DIR", "");
      if (data.Length == 0) return Fail("The profile file " + confPath + " is damaged (no DATA_DIR). Run: doppel doctor");
      string exe = FindClaude(conf);
      if (exe == null)
        return Fail("Claude Desktop isn't installed for this Windows user.\nInstall it from claude.ai/download, then open this profile again.");

      string family = Get(conf, "CLAUDE_FAMILY", "Claude_pzs8sxrjxfjjc");
      string name = Get(conf, "NAME", "");
      string why = Unsafe(data, family);
      if (why != null) return Fail("doppel won't open this profile: its data folder\n" + data + "\nis unsafe (" + why + ").\n\nRun: doppel doctor");
      bool share = Get(conf, "SHARE_CODE", "0") == "1";
      string code = Get(conf, "CODE_DIR", "");
      if (!share && code.Length > 0) {
        why = Unsafe(code, family);
        if (why != null) return Fail("doppel won't open this profile: its Claude Code folder\n" + code + "\nis unsafe (" + why + ").\n\nRun: doppel doctor");
      }

      MakeProfileDir(data, name);
      if (share) {
        Environment.SetEnvironmentVariable("CLAUDE_CONFIG_DIR", null);
      } else if (code.Length > 0) {
        MakeProfileDir(code, name);
        Environment.SetEnvironmentVariable("CLAUDE_CONFIG_DIR", code);
      }

      StringBuilder cmd = new StringBuilder(Quote("--user-data-dir=" + data));
      for (int i = 1; i < args.Length; i++) { cmd.Append(' '); cmd.Append(Quote(args[i])); }
      ProcessStartInfo psi = new ProcessStartInfo(exe, cmd.ToString());
      psi.UseShellExecute = false;   // inherit our environment (CLAUDE_CONFIG_DIR)
      psi.WorkingDirectory = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
      try { Process.Start(psi); }
      catch (Exception e) { return Fail("Couldn't start Claude:\n" + exe + "\n\n" + e.Message); }
      return 0;
    }
  }
}
'@

function Get-LauncherVersion {
  if (-not (Test-Path -LiteralPath $Launcher)) { return '' }
  return [Diagnostics.FileVersionInfo]::GetVersionInfo($Launcher).FileVersion
}

function Install-Launcher([switch]$Force) {
  if (-not $Force -and (Get-LauncherVersion) -eq $LauncherVersion) { return }
  New-Item -ItemType Directory -Force -Path $BinDir | Out-Null
  $tmp = Join-Path $BinDir ("doppel-launch.new-" + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.exe')
  $src = $LauncherSource.Replace('__VERSION__', $LauncherVersion)
  try {
    Add-Type -TypeDefinition $src -OutputAssembly $tmp -OutputType WindowsApplication | Out-Null
  } catch {
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    Die "Couldn't build the launcher: $($_.Exception.Message)"
  }
  for ($i = 0; $i -lt 5; $i++) {
    try { Move-Item -LiteralPath $tmp -Destination $Launcher -Force; return } catch { Start-Sleep -Milliseconds 400 }
  }
  Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
  Die "Couldn't replace $Launcher (is it in use?)."
}

# ---------------------------------------------------------------------------
# Icons: Claude's own tile with a coloured badge, written as a multi-size .ico.
# ---------------------------------------------------------------------------
function Get-BaseLogo {
  $c = Get-Claude
  $best = $null; $bestScore = -1
  foreach ($f in @($c.logos)) {
    if (-not $f -or -not (Test-Path -LiteralPath $f)) { continue }
    try {
      $img = [Drawing.Image]::FromStream((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($f))))
      $score = $img.Width
      if ($f -like '*unplated*') { $score += 10000 }   # no tile background
      if ($f -like '*contrast*') { $score -= 20000 }
      if ($score -gt $bestScore) { if ($best) { $best.Dispose() }; $best = $img; $bestScore = $score } else { $img.Dispose() }
    } catch { }
  }
  if (-not $best -and $c.exe -and (Test-Path -LiteralPath $c.exe)) {
    try { $best = ([Drawing.Icon]::ExtractAssociatedIcon($c.exe)).ToBitmap() } catch { }
  }
  return $best
}

function Get-ProfileIcons([string]$name) {
  if (-not (Test-Path -LiteralPath $IconsDir)) { return @() }
  $re = '^' + [regex]::Escape($name) + '-[0-9a-f]{8}\.ico$'
  return @(Get-ChildItem -LiteralPath $IconsDir -Filter "$name-*.ico" -File | Where-Object { $_.Name -match $re })
}

function Write-Ico([string]$path, $pngs, $sizes) {
  $ms = New-Object IO.MemoryStream
  $w = New-Object IO.BinaryWriter $ms
  $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$pngs.Count)
  $offset = 6 + 16 * $pngs.Count
  for ($i = 0; $i -lt $pngs.Count; $i++) {
    $s = $sizes[$i]; $b = if ($s -ge 256) { 0 } else { $s }
    $w.Write([byte]$b); $w.Write([byte]$b); $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$pngs[$i].Length); $w.Write([uint32]$offset)
    $offset += $pngs[$i].Length
  }
  foreach ($p in $pngs) { $w.Write([byte[]]$p) }
  $w.Flush()
  [IO.File]::WriteAllBytes($path, $ms.ToArray())
}

# Draws the profile icon and returns its path ('' if it couldn't).
function New-ProfileIcon($p) {
  Add-Type -AssemblyName System.Drawing
  New-Item -ItemType Directory -Force -Path $IconsDir | Out-Null
  $base = Get-BaseLogo
  if (-not $base) { Warn "Couldn't find Claude's icon; the shortcut uses the default icon."; return '' }
  $sizes = @(16, 24, 32, 48, 64, 256)
  $pngs = New-Object System.Collections.Generic.List[byte[]]
  try {
    foreach ($s in $sizes) {
      $bmp = New-Object Drawing.Bitmap $s, $s, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
      $g = [Drawing.Graphics]::FromImage($bmp)
      $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
      $g.TextRenderingHint = 'AntiAliasGridFit'
      $g.DrawImage($base, 0, 0, $s, $s)
      if ($p.COLOR -ne 'none') {
        $k = $s / 1024.0
        $D = 440 * $k; $cx = 780 * $k; $cy = 780 * $k; $ring = 26 * $k
        $hex = $Palette[$p.COLOR]
        $col = [Drawing.Color]::FromArgb(255, [Convert]::ToInt32($hex.Substring(0, 2), 16), [Convert]::ToInt32($hex.Substring(2, 2), 16), [Convert]::ToInt32($hex.Substring(4, 2), 16))
        $g.FillEllipse([Drawing.Brushes]::White, [single]($cx - $D / 2 - $ring), [single]($cy - $D / 2 - $ring), [single]($D + 2 * $ring), [single]($D + 2 * $ring))
        $brush = New-Object Drawing.SolidBrush $col
        $g.FillEllipse($brush, [single]($cx - $D / 2), [single]($cy - $D / 2), [single]$D, [single]$D)
        $brush.Dispose()
        if ($p.LABEL -and $s -ge 32) {
          $em = if ($p.LABEL.Length -gt 1) { 190 * $k } else { 250 * $k }
          $font = New-Object Drawing.Font 'Segoe UI Semibold', ([single]$em), ([Drawing.FontStyle]::Regular), ([Drawing.GraphicsUnit]::Pixel)
          $fmt = New-Object Drawing.StringFormat
          $fmt.Alignment = 'Center'; $fmt.LineAlignment = 'Center'
          $rect = New-Object Drawing.RectangleF ([single]($cx - $D / 2)), ([single]($cy - $D / 2)), ([single]$D), ([single]$D)
          $g.DrawString($p.LABEL, $font, [Drawing.Brushes]::White, $rect, $fmt)
          $font.Dispose(); $fmt.Dispose()
        }
      }
      $g.Dispose()
      $ms = New-Object IO.MemoryStream
      $bmp.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
      $bmp.Dispose()
      $pngs.Add($ms.ToArray())
    }
  } catch {
    Warn "Couldn't draw the profile icon ($($_.Exception.Message)); the shortcut uses the default icon."
    return ''
  } finally { $base.Dispose() }
  # A new file name each time, so Explorer's icon cache shows the change.
  $stamp = [guid]::NewGuid().ToString('N').Substring(0, 8)
  $path = Join-Path $IconsDir "$($p.NAME)-$stamp.ico"
  Write-Ico $path $pngs $sizes
  Get-ProfileIcons $p.NAME | Where-Object { $_.FullName -ne $path } |
    ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
  return $path
}

# ---------------------------------------------------------------------------
# Shortcuts
# ---------------------------------------------------------------------------
function Read-Shortcut([string]$path) {
  if (-not (Test-Path -LiteralPath $path)) { return $null }
  $sh = New-Object -ComObject WScript.Shell
  $l = $sh.CreateShortcut($path)
  return [pscustomobject]@{ Target = $l.TargetPath; Arguments = $l.Arguments; Icon = $l.IconLocation }
}
function Test-OurShortcut([string]$path) {
  $s = Read-Shortcut $path
  return ($null -ne $s -and $s.Target -and (SamePath $s.Target $Launcher))
}
function Write-Shortcut([string]$path, $p, [switch]$Replace) {
  if ((Test-Path -LiteralPath $path) -and -not (Test-OurShortcut $path) -and -not $Replace) {
    Warn "$path already exists and isn't a doppel shortcut; left it as it is."
    return
  }
  New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
  $sh = New-Object -ComObject WScript.Shell
  $l = $sh.CreateShortcut($path)
  $l.TargetPath = $Launcher
  $l.Arguments = Q (ProfileFile $p.NAME)
  $l.WorkingDirectory = $env:USERPROFILE
  $l.Description = "$($p.DISPLAY): Claude with its own account (doppel profile '$($p.NAME)')"
  if ($p.ICON -and (Test-Path -LiteralPath $p.ICON)) { $l.IconLocation = "$($p.ICON),0" }
  $l.Save()
}

# Writes everything a profile needs besides its conf: launcher, icon,
# shortcuts, folders. Updates ICON/CLAUDE_* in $p and saves it.
function Update-ProfileFiles($p, [switch]$ReplaceShortcuts) {
  $c = Get-Claude
  Assert-SafeTarget $p.DATA_DIR 'the data folder'
  if ($p.SHARE_CODE -ne '1') { Assert-SafeTarget $p.CODE_DIR 'the Claude Code folder' }
  Install-Launcher
  $p.CLAUDE_FAMILY = $c.family
  $p.CLAUDE_EXE = $c.exeRel
  Say "Drawing its icon ($(IconDesc $p.COLOR $p.LABEL))"
  $p.ICON = New-ProfileIcon $p
  Write-Profile $p
  Say "Adding the Start menu shortcut"
  Write-Shortcut (ShortcutPath $p) $p -Replace:$ReplaceShortcuts
  if ($p.DESKTOP -eq '1') { Write-Shortcut (DesktopShortcutPath $p) $p -Replace:$ReplaceShortcuts }
  New-ProfileDir $p.DATA_DIR $p.NAME 'the data folder'
  if ($p.SHARE_CODE -ne '1') { New-ProfileDir $p.CODE_DIR $p.NAME 'the Claude Code folder' }
}

# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------
function Take-Value($list, [ref]$i, [string]$opt) {
  if ($i.Value + 1 -ge $list.Count) { Die "$opt needs a value." }
  $i.Value++
  return [string]$list[$i.Value]
}

function Cmd-Create($a) {
  $name = ''; $display = ''; $dataDir = ''; $codeDir = ''; $share = $false; $copyFrom = ''; $color = ''; $label = $null; $desktop = $false
  for ($i = 0; $i -lt $a.Count; $i++) {
    $x = [string]$a[$i]
    switch -CaseSensitive ($x) {
      '--name' { $display = Take-Value $a ([ref]$i) $x }
      '--data-dir' { $dataDir = Take-Value $a ([ref]$i) $x }
      '--code-dir' { $codeDir = Take-Value $a ([ref]$i) $x }
      '--share-code-dir' { $share = $true }
      '--copy-sessions-from' { $copyFrom = Take-Value $a ([ref]$i) $x }
      '--color' { $color = Take-Value $a ([ref]$i) $x }
      '--label' { $label = Take-Value $a ([ref]$i) $x }
      '--desktop' { $desktop = $true }
      { $_ -in '-y', '--yes' } { $script:AssumeYes = $true }
      default {
        if ($x.StartsWith('-')) { Die "Unknown option for create: $x" }
        if ($name) { Die "create takes one profile name." }
        $name = $x
      }
    }
  }
  if (-not $name) { Die 'Usage: doppel create <name> [--name "Claude Work"] [--share-code-dir]' }
  if (-not (ValidProfileName $name)) { Die "Profile names use lowercase letters, digits and dashes (max 31), and can't be 'default'." }
  if (ProfileExists $name) { Die "Profile '$name' already exists. Use 'doppel rebuild $name' to refresh it." }
  if ($share -and $codeDir) { Die "--code-dir and --share-code-dir can't be used together." }
  if ($copyFrom -and $copyFrom -ne 'default' -and -not (ProfileExists $copyFrom)) { Die "No profile named '$copyFrom' to copy sessions from." }
  if ($color -and -not (ValidColor $color)) { Die "Unknown colour '$color'. Pick one of: $($Palette.Keys -join ' ') none" }
  if ($null -ne $label -and -not (ValidLabel $label)) { Die "The label is up to 2 letters or digits." }

  if (-not $display) { $display = "Claude $(TitleCase $name)" }
  $display = $display.Trim()
  if ($display.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) { Die "--name can't contain any of \ / : * ? `" < > |" }
  if ($display -ieq 'Claude' -or $display.EndsWith('.')) { Die "Pick an app name other than your normal Claude's (and not ending in '.')." }

  Require-Claude | Out-Null
  $newData = NormPath $(if ($dataDir) { $dataDir } else { Join-Path $DataRoot "Claude-$(Capitalize $name)" })
  $newCode = NormPath $(if ($codeDir) { $codeDir } else { Join-Path $CodeRoot ".claude-$name" })
  Assert-SafeTarget $newData 'the data folder'
  if (-not $share) { Assert-SafeTarget $newCode 'the Claude Code folder' }
  Assert-NoOverlap $name $newData $(if ($share) { '' } else { $newCode })

  $used = @()
  foreach ($n in (Get-ProfileNames)) {
    $o = Read-Profile $n
    $used += $o.COLOR
    if ($o.DISPLAY -ieq $display) { Die "Profile '$n' is already called '$display'." }
  }

  if (-not $color) {
    # Start from the name's own colour, but prefer one no other profile uses.
    $start = [array]::IndexOf($AutoPalette, (DefaultColor $name))
    $color = $AutoPalette[$start]
    for ($j = 0; $j -lt $AutoPalette.Count; $j++) {
      $cand = $AutoPalette[($start + $j) % $AutoPalette.Count]
      if ($used -notcontains $cand) { $color = $cand; break }
    }
  }
  if ($null -eq $label) { $label = DefaultLabel $name }

  $p = [ordered]@{
    NAME = $name; DISPLAY = $display; DATA_DIR = $newData; CODE_DIR = $newCode
    SHARE_CODE = $(if ($share) { '1' } else { '0' }); COLOR = $color; LABEL = $label
    DESKTOP = $(if ($desktop) { '1' } else { '0' }); ICON = ''; CLAUDE_FAMILY = ''; CLAUDE_EXE = ''
  }

  $lnks = @(ShortcutPath $p); if ($desktop) { $lnks += DesktopShortcutPath $p }
  foreach ($lnk in $lnks) {
    if ((Test-Path -LiteralPath $lnk) -and -not (Test-OurShortcut $lnk)) {
      if (-not (Confirm-Action "$lnk already exists and isn't a doppel shortcut. Replace it?")) { Die "Stopped. Nothing was changed." }
    }
  }
  if ((Test-Path -LiteralPath $newData) -and -not (Test-EmptyDir $newData) -and -not (Test-Path -LiteralPath (Join-Path $newData 'Local State'))) {
    if (-not (Confirm-Action "$newData isn't empty and doesn't look like a Claude data folder. Use it anyway?")) { Die "Stopped. Nothing was changed." }
  }

  Write-Host ""
  Write-Host "New profile `"$name`"" -ForegroundColor White
  Info "Shortcut:     Start menu > $display"
  Info ("Data folder:  $newData" + $(if (Test-Path -LiteralPath $newData) { ' (exists: login and data are reused)' } else { '' }))
  if ($share) { Info "Claude Code:  shares $DefaultCodeDir with your normal Claude" } else { Info "Claude Code:  $newCode" }
  Info ("Icon:         " + (IconDesc $color $label))
  Write-Host ""

  Update-ProfileFiles $p -ReplaceShortcuts

  if ($copyFrom) {
    Write-Host ""
    Cmd-CopySessions @($copyFrom, $name)
  }

  Write-Host ""
  Say "Done. `"$display`" is ready."
  Write-Host @"
    Open it:   doppel open $name   (or the Start menu: "$display")

    First sign-in:
      - Choose "Continue with email" and TYPE the code into the new window.
        Don't click the link in the email, and don't use "Continue with
        Google": both finish through a claude:// link that opens your
        normal Claude.
      - If Claude asks you to sign in again to verify your device, use the
        email code again: the profile counts as a new device.

    Claude updates itself as usual; profiles follow automatically.
"@
}

function Cmd-Rebuild($a) {
  $names = @(); $all = $false
  foreach ($x in $a) {
    if ($x -eq '--all') { $all = $true }
    elseif ($x -in '-y', '--yes') { $script:AssumeYes = $true }
    elseif (([string]$x).StartsWith('-')) { Die "Unknown option for rebuild: $x" }
    else { $names += [string]$x }
  }
  if ($all) { $names = @(Get-ProfileNames) }
  if ($names.Count -eq 0) { if ($all) { Info "No profiles to rebuild."; return }; Die "Usage: doppel rebuild <name>... | --all" }
  Require-Claude | Out-Null
  Say "Building the launcher"
  Install-Launcher -Force
  foreach ($n in $names) {
    $p = Read-Profile $n
    Write-Host ""
    Write-Host "$n (`"$($p.DISPLAY)`")" -ForegroundColor White
    Update-ProfileFiles $p
    Ok "Rebuilt. Login and data were kept."
  }
}

function Cmd-Share($a) {
  if ($a.Count -lt 2 -or $a[1] -notin 'on', 'off') { Die "Usage: doppel share <name> on|off" }
  $p = Read-Profile $a[0]
  if ($a[1] -eq 'on') {
    if ($p.SHARE_CODE -eq '1') { Ok "$($p.DISPLAY) already shares $DefaultCodeDir."; return }
    $p.SHARE_CODE = '1'
  } else {
    if ($p.SHARE_CODE -ne '1') { Ok "$($p.DISPLAY) already has its own Claude Code folder ($($p.CODE_DIR))."; return }
    Assert-SafeTarget $p.CODE_DIR 'the Claude Code folder'
    Assert-NoOverlap $p.NAME $p.DATA_DIR $p.CODE_DIR
    $p.SHARE_CODE = '0'
    New-ProfileDir $p.CODE_DIR $p.NAME 'the Claude Code folder'
  }
  Write-Profile $p
  if ($p.SHARE_CODE -eq '1') {
    Ok "$($p.DISPLAY) now shares $DefaultCodeDir (CLAUDE.md, skills, settings, history) with your normal Claude."
    Warn "Don't continue the SAME Code session in two apps at once: both would write to one history file."
  } else {
    Ok "$($p.DISPLAY) now uses its own Claude Code folder: $($p.CODE_DIR)"
  }
  if (Test-ProfileRunning $p.DATA_DIR) { Info "It's running: the change applies the next time you open it." }
}

function Cmd-Style($a) {
  $name = ''; $color = ''; $label = $null
  for ($i = 0; $i -lt $a.Count; $i++) {
    $x = [string]$a[$i]
    switch -CaseSensitive ($x) {
      '--color' { $color = Take-Value $a ([ref]$i) $x }
      '--label' { $label = Take-Value $a ([ref]$i) $x }
      { $_ -in '-y', '--yes' } { $script:AssumeYes = $true }
      default { if ($x.StartsWith('-')) { Die "Unknown option for style: $x" }; $name = $x }
    }
  }
  if (-not $name) { Die "Usage: doppel style <name> [--color <$($Palette.Keys -join '|')|none>] [--label XY]" }
  if (-not $color -and $null -eq $label) { Die "Give --color and/or --label." }
  if ($color -and -not (ValidColor $color)) { Die "Unknown colour '$color'. Pick one of: $($Palette.Keys -join ' ') none" }
  if ($null -ne $label -and -not (ValidLabel $label)) { Die "The label is up to 2 letters or digits." }
  $p = Read-Profile $name
  Require-Claude | Out-Null
  if ($color) { $p.COLOR = $color }
  if ($null -ne $label) { $p.LABEL = $label }
  Update-ProfileFiles $p
  Ok ("$($p.DISPLAY) now has this icon: " + (IconDesc $p.COLOR $p.LABEL) + ".")
  Info "The Start menu shows it right away; the taskbar shows Claude's icon while it runs."
}

function Resolve-Target([string]$n) {
  if ($n -eq 'default') {
    $c = Get-Claude
    return [pscustomobject]@{ Label = 'your normal Claude'; DataDir = $c.dataDir; IsDefault = $true }
  }
  $p = Read-Profile $n
  return [pscustomobject]@{ Label = $p.DISPLAY; DataDir = $p.DATA_DIR; IsDefault = $false }
}

function Copy-NewFiles([string]$from, [string]$to, [string[]]$skipTop) {
  $count = 0
  $fromN = NormPath $from
  foreach ($f in @(Get-ChildItem -LiteralPath $fromN -Recurse -File -Force -ErrorAction SilentlyContinue)) {
    $rel = $f.FullName.Substring($fromN.Length).TrimStart('\')
    $top = ($rel -split '\\')[0]
    if ($skipTop -and ($skipTop -contains $top)) { continue }
    $dest = Join-Path $to $rel
    if (Test-Path -LiteralPath $dest) { continue }
    New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
    Copy-Item -LiteralPath $f.FullName -Destination $dest
    $count++
  }
  return $count
}

function Cmd-CopySessions($a) {
  $from = ''; $to = ''; $worktrees = $false
  foreach ($x in $a) {
    $x = [string]$x
    if ($x -eq '--with-worktrees') { $worktrees = $true }
    elseif ($x -in '-y', '--yes') { $script:AssumeYes = $true }
    elseif ($x.StartsWith('-')) { Die "Unknown option for copy-sessions: $x" }
    elseif (-not $from) { $from = $x } elseif (-not $to) { $to = $x } else { Die "Too many arguments." }
  }
  if (-not $from -or -not $to) { Die "Usage: doppel copy-sessions <from> <to> [--with-worktrees]   (use 'default' for your normal Claude)" }
  if ($to -eq 'default') { Die "doppel never writes to your normal Claude. Pick a profile as the target." }
  if ($from -eq $to) { Die "Source and target are the same." }
  $src = Resolve-Target $from; $dst = Resolve-Target $to
  $srcDir = Join-Path $src.DataDir $SessionsSubdir; $dstDir = Join-Path $dst.DataDir $SessionsSubdir
  if (-not (Test-Path -LiteralPath $srcDir)) { Die "$($src.Label) has no Code sessions to copy ($srcDir not found)." }
  Assert-SafeTarget $dstDir 'the sessions folder'
  Require-Quit $dst.DataDir $dst.Label

  if (Test-Path -LiteralPath $dstDir) {
    $bk = "$dstDir.bak-$(Timestamp)"
    Say "Backing up $($dst.Label)'s session list to $bk"
    Copy-Item -LiteralPath $dstDir -Destination $bk -Recurse
  }
  New-Item -ItemType Directory -Force -Path $dstDir | Out-Null
  Say "Copying Code sessions from $($src.Label) to $($dst.Label)"
  $n = Copy-NewFiles $srcDir $dstDir @()
  Ok "Copied $n new file(s). Existing sessions in $($dst.Label) were left as they were."
  if ($worktrees) {
    $sw = Join-Path $src.DataDir 'git-worktrees.json'; $dw = Join-Path $dst.DataDir 'git-worktrees.json'
    if (-not (Test-Path -LiteralPath $sw)) { Info "$($src.Label) has no git-worktrees.json; nothing to copy for worktrees." }
    elseif ((Test-Path -LiteralPath $dw) -and (Get-Item -LiteralPath $dw).Length -gt 2) { Warn "$($dst.Label) already has git-worktrees.json; left it as it is." }
    else { Copy-Item -LiteralPath $sw -Destination $dw -Force; Ok "Copied git-worktrees.json (worktree sessions can now open)" }
  }
  Info "Only sessions for the account signed in to $($dst.Label) will show there."
}

function Profile-Json($p) {
  $lnk = ShortcutPath $p
  return [ordered]@{
    name = $p.NAME; display = $p.DISPLAY; shortcut = $lnk; data_dir = $p.DATA_DIR; code_dir = (EffectiveCodeDir $p); own_code_dir = $p.CODE_DIR
    share_code = ($p.SHARE_CODE -eq '1'); color = $p.COLOR; label = $p.LABEL; icon = $p.ICON
    desktop_shortcut = ($p.DESKTOP -eq '1'); installed = (Test-OurShortcut $lnk); running = (Test-ProfileRunning $p.DATA_DIR)
  }
}

function Cmd-List($a) {
  $asJson = ($a -contains '--json')
  $c = Get-Claude
  $names = @(Get-ProfileNames)
  if ($asJson) {
    $profiles = @(); foreach ($n in $names) { $profiles += , (Profile-Json (Read-Profile $n)) }
    $pal = @(); foreach ($k in $Palette.Keys) { $pal += , ([ordered]@{ name = $k; hex = $Palette[$k] }) }
    Out-Json ([ordered]@{
      doppel = $DoppelVersion; platform = 'windows'; palette = $pal
      claude = [ordered]@{ installed = [bool]$c.installed; running = (Test-DefaultRunning); version = $c.version; exe = $c.exe
        data_dir = $c.dataDir; code_dir = $DefaultCodeDir; package_family = $c.family }
      launcher = [ordered]@{ path = $Launcher; version = (Get-LauncherVersion) }
      profiles = $profiles
    })
    return
  }
  if ($c.installed) {
    Write-Host "default" -ForegroundColor White -NoNewline
    Write-Host "  Claude $($c.version)$(if (Test-DefaultRunning) { '  running' })"
    Info "data: $($c.dataDir)"
  } else {
    Write-Host "default" -ForegroundColor White -NoNewline; Write-Host "  " -NoNewline; Write-Host "Claude Desktop isn't installed" -ForegroundColor Red
  }
  if ($names.Count -eq 0) { Info "No profiles yet. Create one with: doppel create work"; return }
  foreach ($n in $names) {
    $p = Read-Profile $n
    $state = if (-not (Test-OurShortcut (ShortcutPath $p))) { 'shortcut missing (run doppel doctor --fix)' } elseif (Test-ProfileRunning $p.DATA_DIR) { 'running' } else { 'stopped' }
    Write-Host $n -ForegroundColor White -NoNewline
    Write-Host "  `"$($p.DISPLAY)`"  $state"
    Info "data: $($p.DATA_DIR)"
    if ($p.SHARE_CODE -eq '1') { Info "code: $DefaultCodeDir (shared)" } else { Info "code: $($p.CODE_DIR)" }
  }
}

function Cmd-Open($a) {
  if ($a.Count -lt 1) { Die "Usage: doppel open <name>" }
  $n = [string]$a[0]
  $c = Require-Claude
  if ($n -eq 'default') {
    if ($env:DOPPEL_CLAUDE_EXE) { Start-Process -FilePath $c.exe | Out-Null }
    elseif ($c.aumid) { Start-Process "shell:AppsFolder\$($c.aumid)" | Out-Null }
    else { Start-Process -FilePath $c.exe | Out-Null }
    return
  }
  $null = Read-Profile $n   # fails clearly if the profile is missing
  Install-Launcher
  Start-Process -FilePath $Launcher -ArgumentList (Q (ProfileFile $n)) | Out-Null
}

function Cmd-Code($a) {
  if ($a.Count -lt 1) { Die "Usage: doppel code <name> [claude args...]" }
  $n = [string]$a[0]
  $rest = @(); if ($a.Count -gt 1) { $rest = @($a[1..($a.Count - 1)]) }
  $cli = Get-Command claude -CommandType Application, ExternalScript -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $cli) { Die "The 'claude' CLI isn't on your PATH." }
  $old = $env:CLAUDE_CONFIG_DIR
  try {
    if ($n -ne 'default') {
      $p = Read-Profile $n
      if ($p.SHARE_CODE -eq '1') { Remove-Item Env:\CLAUDE_CONFIG_DIR -ErrorAction SilentlyContinue }
      else { $env:CLAUDE_CONFIG_DIR = $p.CODE_DIR }
    }
    & $cli.Source @rest
    $script:ExitCode = $LASTEXITCODE
  } finally { if ($null -ne $old) { $env:CLAUDE_CONFIG_DIR = $old } }
}

function Cmd-Remove($a) {
  $name = ''; $purge = $false
  foreach ($x in $a) {
    $x = [string]$x
    if ($x -eq '--purge') { $purge = $true }
    elseif ($x -in '-y', '--yes') { $script:AssumeYes = $true }
    elseif ($x.StartsWith('-')) { Die "Unknown option for remove: $x" }
    else { $name = $x }
  }
  if (-not $name) { Die "Usage: doppel remove <name> [--purge]" }
  $p = Read-Profile $name
  Require-Quit $p.DATA_DIR $p.DISPLAY
  if (-not (Confirm-Action "Remove the profile '$name' ($($p.DISPLAY))?")) { Die "Stopped. Nothing was changed." }
  foreach ($lnk in (ShortcutPath $p), (DesktopShortcutPath $p)) {
    if ((Test-Path -LiteralPath $lnk) -and (Test-OurShortcut $lnk)) { Remove-Item -LiteralPath $lnk -Force; Ok "Removed $lnk" }
  }
  Get-ProfileIcons $name | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force }
  if ($purge) {
    # Check both folders before deleting either.
    $dirs = @(@{ Path = $p.DATA_DIR; What = 'the data folder' }, @{ Path = $p.CODE_DIR; What = 'the Claude Code folder' })
    $toDelete = @()
    foreach ($d in $dirs) {
      $st = Get-PurgeState $d.Path $name $d.What
      if ($st -eq 'ok') { $toDelete += $d.Path }
      elseif ($st -ne 'absent') { Info "Keeping $($d.Path): $st. Delete it yourself if you don't need it." }
    }
    if ($toDelete.Count -and (Confirm-Action "Also delete $($toDelete -join ' and ')? Chats stay on the account; local settings are lost.")) {
      foreach ($d in $toDelete) { Remove-Tree $d; Ok "Removed $d" }
    }
  } else {
    Info "Kept $($p.DATA_DIR) (use --purge to delete it)."
  }
  Remove-Item -LiteralPath (ProfileFile $name) -Force
  Ok "Profile '$name' removed. Your normal Claude was not touched."
}

function Cmd-Backup($a) {
  $name = if ($a.Count -ge 1) { [string]$a[0] } else { 'default' }
  $t = Resolve-Target $name
  if (-not (Test-Path -LiteralPath $t.DataDir)) { Die "$($t.DataDir) does not exist." }
  Require-Quit $t.DataDir $t.Label -IsDefault:$t.IsDefault
  $dest = Join-Path $BackupRoot "$name-$(Timestamp)"
  New-Item -ItemType Directory -Force -Path $dest | Out-Null
  Say "Backing up $($t.Label) to $dest (skipping the large Cowork VM image)"
  $n = Copy-NewFiles $t.DataDir $dest @('vm_bundles')
  Ok "Backup saved to $dest ($n files)"
  Info "To restore: quit the app, then copy the folder back over $($t.DataDir)"
}

# doctor ----------------------------------------------------------------------
function Cmd-Doctor($a) {
  $fix = $a -contains '--fix'; $asJson = $a -contains '--json'
  foreach ($x in $a) { if ($x -notin '--fix', '--json', '-y', '--yes') { Die "Unknown option for doctor: $x" } }
  $c = Get-Claude
  $problems = 0
  $global = New-Object System.Collections.Generic.List[object]
  function Add-Check($list, [string]$status, [string]$msg) {
    $list.Add([ordered]@{ status = $status; message = $msg })
    if (-not $asJson) { switch ($status) { 'ok' { Ok $msg } 'warn' { Meh $msg } default { Bad $msg } } }
  }
  if (-not $asJson) { Write-Host "doppel $DoppelVersion (Windows)" -ForegroundColor White }
  if ($c.installed) { Add-Check $global ok "Claude $($c.version) is installed ($($c.family))" }
  else { Add-Check $global bad "Claude Desktop isn't installed for this Windows user"; $problems++ }
  $lv = Get-LauncherVersion
  $launcherBad = $false
  if ($lv -eq $LauncherVersion) { Add-Check $global ok "Launcher $lv" }
  elseif ($lv) { Add-Check $global warn "Launcher is $lv, this doppel ships $LauncherVersion"; $launcherBad = $true }
  elseif (@(Get-ProfileNames).Count -gt 0) { Add-Check $global bad "Launcher is missing: profile shortcuts won't open"; $launcherBad = $true; $problems++ }
  if (-not $env:DOPPEL_CLAUDE_EXE) {
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\claude-desktop.exe'
    if (Test-Path -LiteralPath $alias) { Add-Check $global ok "App alias claude-desktop.exe is on" }
    else { Add-Check $global warn "App alias claude-desktop.exe is off (fine: the launcher finds Claude through its package)" }
  }
  Add-Check $global ok "claude:// links stay with your normal Claude: sign in to profiles with the email code"

  $fixable = @()
  $profilesOut = @()
  foreach ($n in (Get-ProfileNames)) {
    $checks = New-Object System.Collections.Generic.List[object]
    $needs = $false
    $p = $null
    if (-not $asJson) { Write-Host ""; Write-Host $n -ForegroundColor White }
    try { $p = Read-Profile $n } catch { Add-Check $checks bad ($_.Exception.Message -replace '^DOPPEL:', ''); $problems++ }
    if ($p) {
      if (-not $asJson) { Info "`"$($p.DISPLAY)`"" }
      $lnk = ShortcutPath $p
      $s = Read-Shortcut $lnk
      if (-not $s) { Add-Check $checks bad "Start menu shortcut is missing"; $needs = $true }
      elseif (-not ($s.Target -and (SamePath $s.Target $Launcher))) { Add-Check $checks bad "Start menu shortcut doesn't point at doppel's launcher"; $needs = $true }
      elseif ($s.Arguments -ne (Q (ProfileFile $n))) { Add-Check $checks bad "Start menu shortcut opens a different profile file"; $needs = $true }
      else { Add-Check $checks ok "Start menu shortcut opens this profile" }
      if ($p.DESKTOP -eq '1' -and -not (Test-OurShortcut (DesktopShortcutPath $p))) { Add-Check $checks bad "Desktop shortcut is missing"; $needs = $true }
      if ($p.ICON -and (Test-Path -LiteralPath $p.ICON)) { Add-Check $checks ok ("Has its icon (" + (IconDesc $p.COLOR $p.LABEL) + ")") }
      else { Add-Check $checks warn "Doesn't have its icon yet"; $needs = $true }
      if ($c.installed -and $p.CLAUDE_FAMILY -and $p.CLAUDE_FAMILY -ne $c.family) { Add-Check $checks warn "Made for Claude package $($p.CLAUDE_FAMILY), installed is $($c.family)"; $needs = $true }
      $unsafe = $false
      try { Assert-SafeTarget $p.DATA_DIR 'the data folder' } catch { $unsafe = $true; Add-Check $checks bad ($_.Exception.Message -replace '^DOPPEL:', ''); $problems++ }
      if (-not $unsafe) {
        if (Test-Path -LiteralPath $p.DATA_DIR) { Add-Check $checks ok "Data folder: $($p.DATA_DIR)" }
        else { Add-Check $checks warn "Data folder doesn't exist yet (it's created on first launch)" }
      }
      if ($p.SHARE_CODE -eq '1') { Add-Check $checks ok "Shares $DefaultCodeDir with your normal Claude" }
      elseif (Test-Path -LiteralPath $p.CODE_DIR) { Add-Check $checks ok "Claude Code folder: $($p.CODE_DIR)" }
      else { Add-Check $checks warn "Claude Code folder doesn't exist yet: $($p.CODE_DIR)" }
      if (Test-ProfileRunning $p.DATA_DIR) { Add-Check $checks ok "Running" }
      if ($needs -or $launcherBad) { $fixable += $n; if ($needs) { $problems++ } }
    }
    $profilesOut += , ([ordered]@{ name = $n; needs_rebuild = ($needs -or $launcherBad); checks = $checks.ToArray() })
  }

  if ($fix -and ($fixable.Count -gt 0 -or $launcherBad) -and $c.installed) {
    # Repair, then run the checks again so the result reflects what's true now.
    $fixed = @()
    if (-not $asJson) { Write-Host ""; Say "Fixing" }
    Install-Launcher -Force
    foreach ($n in $fixable) {
      try { $fp = Read-Profile $n; if ($asJson) { Update-ProfileFiles $fp *> $null } else { Update-ProfileFiles $fp }; $fixed += $n }
      catch { Warn "Couldn't fix ${n}: $($_.Exception.Message -replace '^DOPPEL:', '')" }
    }
    $script:DoctorFixed = $fixed
    if (-not $asJson) { Write-Host ""; Say "Checking again" }
    Cmd-Doctor @($a | Where-Object { $_ -ne '--fix' })
    return
  }
  $fixed = @($script:DoctorFixed)

  if ($asJson) {
    Out-Json ([ordered]@{ doppel = $DoppelVersion; platform = 'windows'; checks = $global.ToArray(); profiles = $profilesOut; problems = $problems; fixed = $fixed })
    if ($problems -gt 0) { $script:ExitCode = 1 }
    return
  }
  Write-Host ""
  if ($fixed.Count) { Ok "Fixed: $($fixed -join ', ')" }
  if ($problems -eq 0) { Ok "No problems found." }
  else {
    Bad "$problems problem(s)."
    if (-not $fix -and $fixable.Count) { Info "Run 'doppel doctor --fix' to repair: $($fixable -join ', ')" }
    $script:ExitCode = 1
  }
}

function Show-Usage {
  Write-Host @"
doppel $DoppelVersion for Windows: run several Claude Desktop accounts side by side.

Usage:
  doppel create <name> [options]   Make a profile (Start menu shortcut with its own data folder)
      --name "Claude Work"           Name in the Start menu (default: Claude <Name>)
      --share-code-dir               Share $DefaultCodeDir with your normal Claude
      --code-dir <path>              Own Claude Code folder (default: $CodeRoot\.claude-<name>)
      --data-dir <path>              Data folder (default: $DataRoot\Claude-<Name>)
      --copy-sessions-from <p>       Copy Code sessions from 'default' or a profile
      --color <c> --label XY         Icon badge ($($Palette.Keys -join ', '), none)
      --desktop                      Also put a shortcut on the desktop
  doppel list [--json]             Show profiles and whether they're running
  doppel open <name>               Open a profile ('default' opens your normal Claude)
  doppel code <name> [args]        Run the Claude Code CLI with that profile's config folder
  doppel share <name> on|off       Share $DefaultCodeDir with your normal Claude, or stop
  doppel style <name> [--color c] [--label XY]   Change the icon badge
  doppel copy-sessions <from> <to> [--with-worktrees]   Copy the Code tab's session list
  doppel backup [<name>|default]   Back up a data folder to $BackupRoot
  doppel rebuild <name>... | --all Recreate shortcuts, icons and the launcher (keeps logins)
  doppel doctor [--fix] [--json]   Check everything; --fix repairs it
  doppel remove <name> [--purge]   Remove a profile; --purge also deletes its folders
  doppel version

Add -y / --yes to skip confirmations.
Unofficial: not made, endorsed or supported by Anthropic.
"@
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
$script:ExitCode = 0
$script:DoctorFixed = @()
try {
  $cmd = if ($ScriptArgs.Count -ge 1) { [string]$ScriptArgs[0] } else { 'help' }
  $rest = @(); if ($ScriptArgs.Count -gt 1) { $rest = @($ScriptArgs[1..($ScriptArgs.Count - 1)]) }
  switch -CaseSensitive ($cmd) {
    'create' { Cmd-Create $rest }
    'list' { Cmd-List $rest }
    'ls' { Cmd-List $rest }
    'open' { Cmd-Open $rest }
    'code' { Cmd-Code $rest }
    'share' { Cmd-Share $rest }
    'style' { Cmd-Style $rest }
    'rebuild' { Cmd-Rebuild $rest }
    'copy-sessions' { Cmd-CopySessions $rest }
    'backup' { Cmd-Backup $rest }
    'doctor' { Cmd-Doctor $rest }
    'remove' { Cmd-Remove $rest }
    'rm' { Cmd-Remove $rest }
    { $_ -in 'version', '--version', '-v' } { [Console]::Out.WriteLine("doppel $DoppelVersion (Windows)") }
    { $_ -in 'help', '--help', '-h', '/?' } { Show-Usage }
    default { Die "Unknown command '$cmd'. Run 'doppel help'." }
  }
} catch {
  $msg = $_.Exception.Message
  if ($msg.StartsWith('DOPPEL:')) { [Console]::Error.WriteLine("error: " + $msg.Substring(7)) }
  else { [Console]::Error.WriteLine("error: $msg"); [Console]::Error.WriteLine($_.ScriptStackTrace) }
  exit 1
}
exit $script:ExitCode
