<#
  Installs doppel for Windows for the current user (no admin rights needed):

    irm https://raw.githubusercontent.com/IyadhKhalfallah/doppel/main/windows/install.ps1 | iex

  It downloads doppel.ps1 and doppel.cmd into %LOCALAPPDATA%\Programs\doppel,
  adds that folder to your user PATH, and refreshes existing profiles. Run it
  again any time to update. Read it first if you like; it's short.
#>
& {
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue'

  $ref = if ($env:DOPPEL_REF) { $env:DOPPEL_REF } else { 'main' }
  $base = "https://raw.githubusercontent.com/IyadhKhalfallah/doppel/$ref/windows"
  $dest = Join-Path $env:LOCALAPPDATA 'Programs\doppel'
  $files = @('doppel.ps1', 'doppel.cmd')

  Write-Host "==> Installing doppel for Windows into $dest" -ForegroundColor Cyan
  New-Item -ItemType Directory -Force -Path $dest | Out-Null
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

  # Download and check both files before replacing anything.
  try {
    foreach ($f in $files) {
      if ($env:DOPPEL_INSTALL_SOURCE) { Copy-Item -LiteralPath (Join-Path $env:DOPPEL_INSTALL_SOURCE $f) -Destination (Join-Path $dest "$f.download") -Force }  # tests: a local folder
      else { Invoke-WebRequest -UseBasicParsing -Uri "$base/$f" -OutFile (Join-Path $dest "$f.download") }
    }
    $ps1 = Get-Content -LiteralPath (Join-Path $dest 'doppel.ps1.download') -Raw
    $cmd = Get-Content -LiteralPath (Join-Path $dest 'doppel.cmd.download') -Raw
    if ($ps1 -notmatch 'doppel for Windows' -or $ps1 -notmatch '\$DoppelVersion' -or $cmd -notmatch 'doppel\.ps1') {
      throw "The download doesn't look like doppel (a proxy or captive portal page?)."
    }
    $t = $null; $e = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($ps1, [ref]$t, [ref]$e)
    if ($e -and $e.Count) { throw "The downloaded doppel.ps1 is incomplete." }
  } catch {
    foreach ($f in $files) { Remove-Item -LiteralPath (Join-Path $dest "$f.download") -Force -ErrorAction SilentlyContinue }
    Write-Host "error: $($_.Exception.Message) Nothing was changed." -ForegroundColor Red
    return
  }
  foreach ($f in $files) { Move-Item -LiteralPath (Join-Path $dest "$f.download") -Destination (Join-Path $dest $f) -Force }

  # Add to the user PATH, keeping %VARIABLES% in it unexpanded.
  $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
  $raw = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
  $kind = if ($raw) { $key.GetValueKind('Path') } else { [Microsoft.Win32.RegistryValueKind]::ExpandString }
  $parts = @($raw -split ';' | Where-Object { $_ })
  $already = $parts | Where-Object { [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\') -ieq $dest }
  if (-not $already) {
    $key.SetValue('Path', (($parts + $dest) -join ';'), $kind)
    Write-Host "    Added $dest to your PATH (new terminals will see it)."
    # Tell Explorer and new terminals that the environment changed.
    if (-not ('DoppelInstall.Env' -as [type])) {
      Add-Type -Namespace DoppelInstall -Name Env -MemberDefinition '[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, UIntPtr w, string l, uint f, uint t, out UIntPtr r);'
    }
    $r = [UIntPtr]::Zero
    [void][DoppelInstall.Env]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 2000, [ref]$r)
  }
  $key.Close()
  if (($env:Path -split ';') -notcontains $dest) { $env:Path = "$env:Path;$dest" }

  $winps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  & $winps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dest 'doppel.ps1') rebuild --all
  if ($LASTEXITCODE -ne 0) {
    Write-Host "doppel is installed, but refreshing your profiles failed (see above). Run 'doppel doctor' for details." -ForegroundColor Yellow
    return
  }
  & $winps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dest 'doppel.ps1') version

  Write-Host ""
  Write-Host "Done. Open a new terminal and run:" -ForegroundColor Green
  Write-Host "    doppel create work"
  Write-Host "    doppel open work"
}
