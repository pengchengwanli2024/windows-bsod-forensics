<#
  collect-bsod.ps1
  Analyses the newest kernel crash dump and writes a short, human-readable report.

    * finds the newest C:\Windows\Minidump\*.dmp (falls back to MEMORY.DMP)
    * runs cdb: !analyze -v + PnP/NTFS blackbox
    * keeps only the lines that matter (bugcheck, args, stack, blackbox)
    * appends every crash from the last 30 days, decoding the BugcheckCode
      that is hidden inside Kernel-Power event 41 (the message alone shows nothing)

  Usage: pwsh -File collect-bsod.ps1 [-OutDir <dir>] [-NoOpen]
  Requires admin (minidump ACL) + cdb (see install-debuggers.ps1).
#>
param([string]$OutDir = '', [switch]$NoOpen)

$ErrorActionPreference = 'Continue'
$cdb = @(
  'C:\Program Files (x86)\Windows Kits\10\Debuggers\x64\cdb.exe',
  'C:\Program Files\Windows Kits\10\Debuggers\x64\cdb.exe'
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $cdb) { Write-Host "cdb.exe not found - run scripts\install-debuggers.ps1 first" -ForegroundColor Red; exit 1 }

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Write-Host "[..] elevating..."
  $a = @('-NoProfile','-ExecutionPolicy','Bypass','-File', ('"' + $PSCommandPath + '"'))
  if ($OutDir) { $a += @('-OutDir', ('"' + $OutDir + '"')) }
  if ($NoOpen) { $a += '-NoOpen' }
  Start-Process -FilePath 'pwsh.exe' -ArgumentList $a -Verb RunAs
  exit
}

if (-not $OutDir) {
  $desktop = Join-Path $env:USERPROFILE 'Desktop'
  if (-not (Test-Path $desktop)) { $desktop = $env:USERPROFILE }
  $OutDir = Join-Path $desktop 'BSOD-analysis'
}
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$stamp  = Get-Date -Format 'yyyyMMdd_HHmmss'
$report = Join-Path $OutDir ('BSOD_' + $stamp + '.txt')

$dump = $null
$mini = Get-ChildItem 'C:\Windows\Minidump\*.dmp' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($mini) { $dump = $mini.FullName }
elseif (Test-Path 'D:\WindowsCrashDumps\MEMORY.DMP') { $dump = 'D:\WindowsCrashDumps\MEMORY.DMP' }
elseif (Test-Path 'C:\Windows\MEMORY.DMP') { $dump = 'C:\Windows\MEMORY.DMP' }

"===== BSOD report $stamp =====" | Out-File $report -Encoding utf8
"dump: $dump" | Out-File $report -Append -Encoding utf8

if ($dump) {
  $env:_NT_SYMBOL_PATH = 'srv*C:\symbols*https://msdl.microsoft.com/download/symbols'
  $raw = Join-Path $OutDir ('raw_' + $stamp + '.log')
  Write-Host "[..] analyzing $dump (symbol download on first run)..."
  & $cdb -z $dump -c '.symfix C:\symbols; .reload; !analyze -v; !blackboxpnp; !blackboxntfs; q' -logo $raw 2>&1 | Out-Null

  $keep = New-Object System.Collections.ArrayList
  $inStack = $false
  foreach ($l in (Get-Content $raw)) {
    if ($l -match '^\s*(BUGCHECK_CODE|BUGCHECK_P1|BUGCHECK_P2|BUGCHECK_P3|BUGCHECK_P4|ERROR_CODE|DISK_HARDWARE_ERROR|PROCESS_NAME|MODULE_NAME|IMAGE_NAME|FAILURE_BUCKET_ID|SYMBOL_NAME)\s*:') { [void]$keep.Add($l); continue }
    if ($l -match 'PnpActivityId|PnpActivityTime|PnpEventInformation|PnpProblemCode|^\s*DeviceId\s*:|NTFS Blackbox|Slow I/O Timeout|Oplock Break') { [void]$keep.Add($l); continue }
    if ($l -match '^STACK_TEXT:') { $inStack = $true; [void]$keep.Add($l); continue }
    if ($inStack) { if ($l.Trim() -eq '') { $inStack = $false; [void]$keep.Add('') } else { [void]$keep.Add($l) } }
  }
  '' | Out-File $report -Append -Encoding utf8
  $keep | Out-File $report -Append -Encoding utf8
  '' | Out-File $report -Append -Encoding utf8
  "raw log: $raw" | Out-File $report -Append -Encoding utf8
} else {
  'no dump found' | Out-File $report -Append -Encoding utf8
}

'===== crashes, last 30 days =====' | Out-File $report -Append -Encoding utf8
Get-WinEvent -FilterHashtable @{LogName='System'; Id=1001,41; StartTime=(Get-Date).AddDays(-30)} -ErrorAction SilentlyContinue |
  Sort-Object TimeCreated | ForEach-Object {
    $m = ($_.Message -replace '\r?\n',' ')
    $extra = ''
    if ($_.Id -eq 41) {
      try {
        $d = ([xml]$_.ToXml()).Event.EventData.Data
        $code = [uint32]$d[0].'#text'
        if ($code -ne 0) { $extra = ('  => Bugcheck 0x{0:X} (P1={1})' -f $code, $d[1].'#text') }
      } catch {}
    }
    $_.TimeCreated.ToString('yyyy-MM-dd HH:mm') + ' [' + $_.Id + ']' + $extra + ' ' + $m.Substring(0, [Math]::Min(110, $m.Length))
  } | Out-File $report -Append -Encoding utf8

'===== storage / power state =====' | Out-File $report -Append -Encoding utf8
(Get-Disk | Select-Object Number, FriendlyName, OperationalStatus, HealthStatus, FirmwareVersion | Format-Table -AutoSize | Out-String -Width 120) | Out-File $report -Append -Encoding utf8
(powercfg /q SCHEME_CURRENT SUB_DISK | Select-String '0x[0-9a-f]{8}' | Select-Object -Last 2 | ForEach-Object { $_.Line.Trim() }) | Out-File $report -Append -Encoding utf8

Write-Host "[ok] $report" -ForegroundColor Green
if (-not $NoOpen) { Start-Process notepad.exe $report }
