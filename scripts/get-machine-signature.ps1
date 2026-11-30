<#
  get-machine-signature.ps1
  Produces a compact, comparable "crash signature" for one machine, so that
  several laptops can be compared side by side (fleet triage).

  Usage:
    pwsh -File get-machine-signature.ps1              # human readable
    pwsh -File get-machine-signature.ps1 -Json        # machine readable
    pwsh -File get-machine-signature.ps1 -OutFile x.txt

  Read-only. No admin needed for most data; System log details may be limited.
#>
param([switch]$Json, [string]$OutFile = '', [int]$Days = 30)

$ErrorActionPreference = 'SilentlyContinue'
$since = (Get-Date).AddDays(-$Days)

function Get-Bugchecks {
  $list = @()
  Get-WinEvent -FilterHashtable @{LogName='System'; Id=41; StartTime=$since} | ForEach-Object {
    try {
      $d = ([xml]$_.ToXml()).Event.EventData.Data
      $c = [uint32]$d[0].'#text'
      if ($c -ne 0) { $list += ('0x' + ('{0:X}' -f $c)) }
    } catch {}
  }
  return $list
}

$os      = Get-CimInstance Win32_OperatingSystem
$cv      = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$cs      = Get-CimInstance Win32_ComputerSystem
$bios    = Get-CimInstance Win32_BIOS

$bugchecks = Get-Bugchecks
$bugTop    = $bugchecks | Group-Object | Sort-Object Count -Descending | ForEach-Object { $_.Name + ' x' + $_.Count }

$ev = Get-WinEvent -FilterHashtable @{LogName='System'; StartTime=$since}
$diskEv   = @($ev | Where-Object { $_.ProviderName -eq 'disk' -and $_.Id -in 51,153,157 })
$iaStorEv = @($ev | Where-Object { $_.ProviderName -match 'iaStor' -or ($_.Message -match 'iaStorVD') })
$ntfsEv   = @($ev | Where-Object { $_.ProviderName -in 'Ntfs','Microsoft-Windows-Ntfs' -and $_.Id -in 50,55,140 })
$wheaEv   = @($ev | Where-Object { $_.ProviderName -match 'WHEA' })

$ctl = Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DeviceName -match 'VMD|NVM Express' } |
       Select-Object DeviceName, DriverVersion

$pwr = powercfg /q SCHEME_CURRENT SUB_DISK | Select-String '0x[0-9a-f]{8}' | Select-Object -Last 2
$aspm = powercfg /q SCHEME_CURRENT SUB_PCIEXPRESS | Select-String '0x[0-9a-f]{8}' | Select-Object -Last 2
$diskIdleVal = ($pwr -join ' ')
$aspmVal     = ($aspm -join ' ')

# ---- classification -------------------------------------------------------
$storageCodes = @('0x7A','0x154','0x3B','0xEF','0x77','0x7B')
$cpuCodes     = @('0x101','0x1E','0x124','0x9C','0x4E','0x1A','0x50')

$sigStorage = 0; $sigCpu = 0
foreach ($b in $bugchecks) { if ($storageCodes -contains $b) { $sigStorage++ }; if ($cpuCodes -contains $b) { $sigCpu++ } }
$sigStorage += [int]($diskEv.Count -gt 0) + [int]($iaStorEv.Count -gt 0)
$sigCpu     += [int]($wheaEv.Count -gt 0)

$verdict =
  if ($bugchecks.Count -eq 0 -and $diskEv.Count -eq 0) { 'CLEAN' }
  elseif ($sigStorage -ge 2 -and $sigStorage -gt $sigCpu) { 'STORAGE-FAMILY (VMD / NVMe dropout)' }
  elseif ($sigCpu -ge 2 -and $sigCpu -gt $sigStorage) { 'CPU-FAMILY (Raptor Lake instability / WHEA)' }
  elseif ($bugchecks.Count -gt 0) { 'MIXED / UNCLEAR - inspect dumps' }
  else { 'NOISE ONLY' }

# ---- output ---------------------------------------------------------------
$obj = [ordered]@{
  Machine      = $cs.Manufacturer + ' ' + $cs.Model
  OS           = $os.Caption + ' ' + $cv.DisplayVersion + ' build ' + $os.BuildNumber + '.' + $cv.UBR
  BIOS         = $bios.SMBIOSBIOSVersion
  CPU          = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name
  RAM_GB       = [math]::Round($cs.TotalPhysicalMemory/1GB)
  Controllers  = ($ctl | ForEach-Object { $_.DeviceName + ' = ' + $_.DriverVersion }) -join ' | '
  Disks        = ((Get-Disk | ForEach-Object { $_.FriendlyName + '/' + $_.FirmwareVersion }) -join ' | ')
  Power_DiskIdle = $diskIdleVal
  Power_ASPM     = $aspmVal
  Bugchecks      = ($bugTop -join ', ')
  Disk51_153_157 = $diskEv.Count
  iaStorResets   = $iaStorEv.Count
  NtfsCorruption = $ntfsEv.Count
  WHEA           = $wheaEv.Count
  Window         = $Days.ToString() + ' days'
  Verdict        = $verdict
}

if ($Json) {
  $txt = $obj | ConvertTo-Json -Compress
} else {
  $sb = New-Object System.Text.StringBuilder
  foreach ($k in $obj.Keys) { [void]$sb.AppendLine(('{0,-16}: {1}' -f $k, $obj[$k])) }
  $txt = $sb.ToString()
}

if ($OutFile) { $txt | Out-File $OutFile -Encoding utf8; Write-Host ('written: ' + $OutFile) }
else { $txt }
