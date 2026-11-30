<#
  install-debuggers.ps1
  Installs "Debugging Tools for Windows" (cdb.exe) without Visual Studio.
  Workaround for: winget install Microsoft.WinDbg -> HTTP 403 from the CDN.

  Strategy: download the Windows SDK offline ISO via go.microsoft.com/fwlink,
  mount it, run the "SDK Debuggers" MSI from \Installers.

  Usage: pwsh -File install-debuggers.ps1 [-KeepImage]
  Requires: admin (self-elevates), internet.
#>
param([switch]$KeepImage)

$ErrorActionPreference = 'Stop'
$cdbCandidates = @(
  'C:\Program Files (x86)\Windows Kits\10\Debuggers\x64\cdb.exe',
  'C:\Program Files\Windows Kits\10\Debuggers\x64\cdb.exe'
)
$existing = $cdbCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($existing) { Write-Host "[ok] cdb already installed: $existing" -ForegroundColor Green; exit 0 }

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin = (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  Write-Host "[..] elevating..."
  Start-Process -FilePath 'pwsh.exe' -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File', ('"' + $PSCommandPath + '"')) -Verb RunAs
  exit
}

$work = Join-Path $env:TEMP 'winsdk-bootstrapper.exe'
$iso  = Join-Path $env:TEMP 'winsdk.iso'
Write-Host "[..] downloading Windows SDK ISO (~1.1 GB)..."
$ProgressPreference = 'SilentlyContinue'
Invoke-WebRequest -Uri 'https://go.microsoft.com/fwlink/?linkid=2196240' -OutFile $work -UseBasicParsing -UserAgent 'Mozilla/5.0'
Write-Host ("[ok] downloaded {0:N0} MB" -f ((Get-Item $work).Length / 1MB))

Copy-Item $work $iso -Force
$img = Mount-DiskImage -ImagePath $iso -PassThru
$drive = ($img | Get-Volume).DriveLetter
if (-not $drive) { throw "failed to mount ISO" }
Start-Sleep -Seconds 2

$msi = Join-Path ($drive + ':\') 'Installers\SDK Debuggers-x86_en-us.msi'
if (-not (Test-Path $msi)) { throw "debuggers MSI not found in ISO: $msi" }

Write-Host "[..] installing SDK Debuggers..."
$msiLog = Join-Path $env:TEMP 'sdk-debuggers.log'
$cmd = '/i "' + $msi + '" /qn /norestart /l*v "' + $msiLog + '"'
$p = Start-Process -FilePath "$env:SystemRoot\System32\msiexec.exe" -ArgumentList $cmd -PassThru -Wait -NoNewWindow
Write-Host ("[..] msiexec exit = " + $p.ExitCode)

Dismount-DiskImage -ImagePath $iso | Out-Null
if (-not $KeepImage) { Remove-Item $iso, $work -Force -ErrorAction SilentlyContinue }

$found = $cdbCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($found) { Write-Host "[ok] cdb installed: $found" -ForegroundColor Green }
else { Write-Host "[!!] install failed, see $msiLog" -ForegroundColor Red; exit 1 }
