param(
  [string]$Target = (Join-Path $env:USERPROFILE '.agents\skills\windows-bsod-forensics')
)

$ErrorActionPreference = 'Stop'
$src = $PSScriptRoot
if (-not (Test-Path (Join-Path $src 'SKILL.md'))) { throw "run install.ps1 from the repo root" }

Write-Host "[..] installing skill to $Target"
New-Item -ItemType Directory -Force -Path $Target | Out-Null

Get-ChildItem $src -Recurse -File |
  Where-Object { $_.FullName -notmatch '[.]git' -and $_.Name -ne 'install.ps1' } |
  ForEach-Object {
    $rel  = $_.FullName.Substring($src.Length).TrimStart('\')
    $dest = Join-Path $Target $rel
    New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
    Copy-Item $_.FullName $dest -Force
  }

Write-Host "[ok] installed. files:"
Get-ChildItem $Target -Recurse -File | ForEach-Object { "     " + $_.FullName.Substring($Target.Length + 1) }