<#
  check-storage-health.ps1
  Read-only risk scan for the "storage device disappears" bugcheck family.
  Produces a PASS / WARN verdict with the evidence behind it.

  Usage: pwsh -File check-storage-health.ps1 [-Days 30] [-OutFile <path>]
  Requires admin (reads System log details + dump folder).
#>
param([int]$Days = 30, [string]$OutFile = '')

$ErrorActionPreference = 'SilentlyContinue'
$lines = New-Object System.Collections.ArrayList
function Add-Line([string]$t = '') { [void]$lines.Add($t); if (-not $OutFile) { Write-Host $t } }
function Section([string]$t) { Add-Line ''; Add-Line ('=== ' + $t + ' ===') }

$warn = New-Object System.Collections.ArrayList

Section '1. System'
$os = Get-CimInstance Win32_OperatingSystem
Add-Line ('  ' + $os.Caption + '  build ' + $os.BuildNumber + '.' + (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').UBR)
Add-Line ('  uptime since ' + $os.LastBootUpTime)
$cs = Get-CimInstance Win32_ComputerSystem
Add-Line ('  ' + $cs.Manufacturer + ' ' + $cs.Model + '   RAM ' + [math]::Round($cs.TotalPhysicalMemory/1GB) + ' GB')
$bios = Get-CimInstance Win32_BIOS
Add-Line ('  BIOS ' + $bios.SMBIOSBIOSVersion + '  (' + $bios.ReleaseDate + ')')

Section '2. Disks / volumes'
Get-Disk | ForEach-Object {
  Add-Line ('  Disk {0}: {1,-40} {2,-8} {3,-8} fw={4}' -f $_.Number, $_.FriendlyName, $_.OperationalStatus, $_.HealthStatus, $_.FirmwareVersion)
  if ($_.HealthStatus -ne 'Healthy') { [void]$warn.Add('disk ' + $_.Number + ' health = ' + $_.HealthStatus) }
}
Get-Volume | Where-Object DriveLetter | ForEach-Object {
  Add-Line ('  {0}: {1} {2} free {3:N1} GB / {4:N1} GB' -f $_.DriveLetter, $_.FileSystemLabel, $_.FileSystem, ($_.SizeRemaining/1GB), ($_.Size/1GB))
}

Section '3. Storage power management'
$q = powercfg /q SCHEME_CURRENT SUB_DISK
$idx = ($q | Where-Object { $_ -match '0x[0-9a-f]{8}' } | Select-Object -Last 2) -join ' '
Add-Line ('  DISKIDLE : ' + (($idx -split '\s+') -join ' '))
$q2 = powercfg /q SCHEME_CURRENT SUB_PCIEXPRESS
$idx2 = ($q2 | Where-Object { $_ -match '0x[0-9a-f]{8}' } | Select-Object -Last 2) -join ' '
Add-Line ('  ASPM     : ' + (($idx2 -split '\s+') -join ' '))
if ($idx -notmatch '0x00000000' -or $idx2 -notmatch '0x00000000') {
  [void]$warn.Add('storage idle timer / ASPM still enabled -> run scripts\storage-power-fix.ps1')
}
$pmOff = 0; $pmTotal = 0
foreach ($d in (Get-CimInstance Win32_DiskDrive)) {
  foreach ($dev in @($d.PNPDeviceID)) {
    $pmTotal++
    $v = (Get-ItemProperty ('HKLM:\SYSTEM\CurrentControlSet\Enum\' + $dev + '\Device Parameters') -Name PnPCapabilities -ErrorAction SilentlyContinue).PnPCapabilities
    if ($v -eq 24) { $pmOff++ }
  }
}
Add-Line ('  PnPCapabilities=0x18 on {0}/{1} disk devices' -f $pmOff, $pmTotal)

Section ('4. Crash / storage events, last ' + $Days + ' days')
$since = (Get-Date).AddDays(-$Days)
$ev = Get-WinEvent -FilterHashtable @{LogName='System'; StartTime=$since}
$ev24 = $ev | Where-Object { $_.TimeCreated -gt (Get-Date).AddHours(-24) }

$bug = $ev | Where-Object { $_.Id -eq 41 -or ($_.Id -eq 1001 -and $_.ProviderName -match 'SystemErrorReporting') } | Sort-Object TimeCreated
if ($bug) {
  Add-Line '  -- crashes --'
  foreach ($e in $bug) {
    if ($e.Id -eq 41) {
      $code = 0; $p1 = ''
      try { $d = ([xml]$e.ToXml()).Event.EventData.Data; $code = [uint32]$d[0].'#text'; $p1 = $d[1].'#text' } catch {}
      if ($code -ne 0) {
        Add-Line ('  {0}  BugCheck 0x{1:X}  P1={2}' -f $e.TimeCreated.ToString('yyyy-MM-dd HH:mm'), $code, $p1)
        if ($code -in 0x7A,0x154,0xEF,0x3B,0x9F,0xF4,0x7B) { [void]$warn.Add('storage-class bugcheck 0x' + ('{0:X}' -f $code) + ' at ' + $e.TimeCreated) }
      }
    } else {
      $m = ($e.Message -replace '\r?\n',' ')
      Add-Line ('  {0}  {1}' -f $e.TimeCreated.ToString('yyyy-MM-dd HH:mm'), $m.Substring(0,[Math]::Min(120,$m.Length)))
    }
  }
} else { Add-Line '  -- no crash events --' }

$diskEv = $ev | Where-Object { $_.ProviderName -eq 'disk' -and $_.Id -in 51,153,157 }
if ($diskEv) {
  $d24 = @($ev24 | Where-Object { $_.ProviderName -eq 'disk' -and $_.Id -in 51,153,157 })
  Add-Line ('  -- disk I/O errors: ' + $diskEv.Count + ' total, ' + $d24.Count + ' in last 24h --')
  $diskEv | Group-Object { $_.Id } | ForEach-Object { Add-Line ('     id ' + $_.Name + ' x' + $_.Count) }
  if ($d24.Count -gt 0) { [void]$warn.Add('NEW disk I/O errors in last 24h (' + $d24.Count + ')') }
  elseif ($diskEv.Count -gt 0) { Add-Line '     (historical only - no new events in 24h)' }
} else { Add-Line '  -- no disk I/O errors --' }

$ntfsEv = $ev | Where-Object { $_.ProviderName -in 'Ntfs','Microsoft-Windows-Ntfs' -and $_.Id -in 55,50,140 }
if ($ntfsEv) {
  $n24 = @($ev24 | Where-Object { $_.ProviderName -in 'Ntfs','Microsoft-Windows-Ntfs' -and $_.Id -in 55,50,140 })
  Add-Line ('  -- NTFS corruption / write failures: ' + $ntfsEv.Count + ' total, ' + $n24.Count + ' in last 24h --')
  if ($n24.Count -gt 0) { [void]$warn.Add('NEW NTFS corruption/write failures in last 24h -> run Repair-Volume -Scan') }
  elseif ($ntfsEv.Count -gt 0) { Add-Line '     (historical only - no new events in 24h)' }
} else { Add-Line '  -- no NTFS corruption events --' }

$whea = $ev | Where-Object { $_.ProviderName -match 'WHEA' }
$w24 = @($ev24 | Where-Object { $_.ProviderName -match 'WHEA' })
Add-Line ('  -- WHEA hardware errors: ' + @($whea).Count + ' total, ' + $w24.Count + ' in last 24h --')
if ($w24.Count -gt 0) { [void]$warn.Add('NEW WHEA hardware errors in last 24h') }

Section '5. Volumes dirty?'
foreach ($d in (Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' } | Select-Object -ExpandProperty DriveLetter)) {
  $r = fsutil dirty query ($d + ':') 2>&1
  Add-Line ('  ' + $d + ': ' + (($r -join ' ') -replace '\s+',' '))
}

Section 'VERDICT'
if ($warn.Count -eq 0) {
  Add-Line '  PASS - no storage failure evidence in the scanned window.'
} else {
  foreach ($w in $warn) { Add-Line ('  WARN - ' + $w) }
}

if ($OutFile) { $lines | Out-File $OutFile -Encoding utf8; Write-Host ('report written: ' + $OutFile) }