<#
  storage-power-fix.ps1
  Stops Windows from powering storage devices down. This is the single most
  common root cause of the "device vanished mid-paging" bugcheck family:
  0x7A (STATUS_NO_SUCH_DEVICE), 0x154, 0x3B with 0xC0000006, 0xEF.

  What it does
    1. "Turn off hard disk after" -> 0 (never), every power scheme, AC + DC
    2. PCIe link state power management (ASPM) -> Off, AC + DC
    3. USB selective suspend + USB3 link power management -> Off
    4. PnPCapabilities = 0x18 on every disk and its parent controller
       (= unchecking "Allow the computer to turn off this device" in Device Manager)

  Usage
    pwsh -File storage-power-fix.ps1            # apply
    pwsh -File storage-power-fix.ps1 -Revert    # undo (restores 20 min / ASPM moderate)
    pwsh -File storage-power-fix.ps1 -WhatIf    # show only

  Requires admin (self-elevates). Reboot required for the device-level part.
#>
param([switch]$Revert, [switch]$WhatIf)

$ErrorActionPreference = 'Continue'

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin = (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  Write-Host "[..] elevating..."
  $a = @('-NoProfile','-ExecutionPolicy','Bypass','-File', ('"' + $PSCommandPath + '"'))
  if ($Revert) { $a += '-Revert' }
  if ($WhatIf) { $a += '-WhatIf' }
  Start-Process -FilePath 'pwsh.exe' -ArgumentList $a -Verb RunAs
  exit
}

$SUB_DISK        = '0012ee47-9041-4b5d-9b77-535fba8b1442'
$DISKIDLE        = '6738e2c4-e8a5-4a42-b16a-e040e769756e'
$SUB_PCIEXPRESS  = '501a4d13-42af-4429-9fd1-a8218c268e20'
$ASPM            = 'ee12f906-d277-404b-b6da-e5fa1a576df5'
$SUB_USB         = '2a737441-1930-4402-8d77-b2bebba308a3'
$USBSUSPEND      = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
$USB3LPM         = 'd4e98f31-5ffe-4ce1-be31-1b38b384c009'

$diskV        = if ($Revert) { 1200 } else { 0 }      # seconds; 1200 = default 20 min
$aspmV        = if ($Revert) { 1 } else { 0 }         # 0=off 1=moderate 2=max savings
$usbV         = if ($Revert) { 1 } else { 0 }

$schemes = (powercfg /list) | ForEach-Object { if ($_ -match '([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})') { $Matches[1] } } | Select-Object -Unique
Write-Host ("[..] power schemes: " + $schemes.Count)

foreach ($s in $schemes) {
  $cmds = @(
    @('setacvalueindex', $s, $SUB_DISK,       $DISKIDLE,   $diskV),
    @('setdcvalueindex', $s, $SUB_DISK,       $DISKIDLE,   $diskV),
    @('setacvalueindex', $s, $SUB_PCIEXPRESS, $ASPM,       $aspmV),
    @('setdcvalueindex', $s, $SUB_PCIEXPRESS, $ASPM,       $aspmV),
    @('setacvalueindex', $s, $SUB_USB,        $USBSUSPEND, $usbV),
    @('setdcvalueindex', $s, $SUB_USB,        $USBSUSPEND, $usbV),
    @('setacvalueindex', $s, $SUB_USB,        $USB3LPM,    0),
    @('setdcvalueindex', $s, $SUB_USB,        $USB3LPM,    0)
  )
  foreach ($c in $cmds) {
    if ($WhatIf) { Write-Host ("    would run: powercfg " + ($c -join ' ')) }
    else { & powercfg @c 2>&1 | Out-Null }
  }
}
if (-not $WhatIf) { & powercfg /setactive SCHEME_CURRENT }

Write-Host ""
Write-Host "=== power settings now (active scheme) ==="
foreach ($p in @(@('DISKIDLE', $SUB_DISK, $DISKIDLE), @('ASPM', $SUB_PCIEXPRESS, $ASPM))) {
  $q = powercfg /q SCHEME_CURRENT $p[1]
  $line = ($q | Where-Object { $_ -match '0x[0-9a-f]{8}' } | Select-Object -Last 2) -join ' ; '
  Write-Host ("  {0}: {1}" -f $p[0], ($line -replace '\s+', ' '))
}

Write-Host ""
Write-Host "=== device power management (PnPCapabilities=0x18) ==="
$targets = @()
foreach ($disk in (Get-CimInstance Win32_DiskDrive)) {
  $targets += @{ Id = $disk.PNPDeviceID; Name = "Disk: " + $disk.Model }
  $parent = (Get-PnpDeviceProperty -InstanceId $disk.PNPDeviceID -KeyName 'DEVPKEY_Device_Parent' -ErrorAction SilentlyContinue).Data
  if ($parent) { $targets += @{ Id = $parent; Name = "Controller of " + $disk.Model } }
}
$targets = $targets | Sort-Object { $_.Id } -Unique

foreach ($t in $targets) {
  $key = 'HKLM:\SYSTEM\CurrentControlSet\Enum\' + $t.Id + '\Device Parameters'
  if ($WhatIf) { Write-Host ("    would set PnPCapabilities on: " + $t.Name); continue }
  if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
  if ($Revert) {
    Remove-ItemProperty -Path $key -Name PnPCapabilities -ErrorAction SilentlyContinue
    Write-Host ("    reverted: " + $t.Name)
  } else {
    New-ItemProperty -Path $key -Name PnPCapabilities -PropertyType DWord -Value 24 -Force | Out-Null
    Write-Host ("    set    : " + $t.Name)
  }
}

Write-Host ""
Write-Host "Done. Device-level changes take effect after a reboot." -ForegroundColor Green