# Tests for tools/flash/af40-flash.ps1 using its -Fake mode (no hardware).
# Run: powershell -NoProfile -ExecutionPolicy Bypass -File tests/flash/test_flash.ps1
# (ASCII only: Windows PowerShell 5.1 reads BOM-less files as ANSI.)
$ErrorActionPreference = 'Stop'
$tool = Join-Path $PSScriptRoot '..\..\tools\flash\af40-flash.ps1'
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("af40-test-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $tmp | Out-Null
$uf2L = Join-Path $tmp 'left.uf2';  Set-Content -Path $uf2L -Value 'L'
$uf2R = Join-Path $tmp 'right.uf2'; Set-Content -Path $uf2R -Value 'R'
$script:pass = 0; $script:fail = 0

function New-Fake($name, $ports, $drives) {
  $path = Join-Path $tmp "$name.json"
  (@{ ports = $ports; drives = $drives } | ConvertTo-Json -Depth 5) | Set-Content -Path $path
  return $path
}
function Port($port, $who, $boots = $true, $returns = $true, $vid = 'VID_1D50&PID_615E') {
  return @{ port = $port; pnp = "USB\$vid&MI_02\6&1"; who = $who; boots = $boots; returns = $returns }
}
function Invoke-Tool($name, $fake, [string[]]$toolArgs) {
  $log = Join-Path $tmp "$name.log"
  $ErrorActionPreference = 'Continue'   # the tool's stderr must not abort the test run
  $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tool @toolArgs -Fake $fake -FakeLog $log `
           -DriveTimeoutSec 1 -GoneTimeoutSec 1 -BackTimeoutSec 1 2>&1
  $rc = $LASTEXITCODE
  $lines = @(); if (Test-Path $log) { $lines = @(Get-Content $log) }
  return @{ rc = $rc; out = @($out | ForEach-Object { "$_" }); log = $lines }
}
function Check($name, [bool]$ok, $res) {
  if ($ok) { $script:pass++ } else {
    $script:fail++
    Write-Output "FAIL: $name (rc=$($res.rc))"
    Write-Output '--- log'; $res.log | ForEach-Object { Write-Output $_ }
    Write-Output '--- out'; $res.out | ForEach-Object { Write-Output $_ }
  }
}
function Idx($res, $line) { return [array]::IndexOf([string[]]$res.log, $line) }

$portL = Port 'COM13' 'AF40 L 1'
$portR = Port 'COM14' 'AF40 R 1'
$portStudio = Port 'COM15' $null
$portOther = Port 'COM7' 'AF40 L 1' $true $true 'VID_2886&PID_8045'

# picks only ports that answered WHO
$f = New-Fake 'pick' @($portL, $portR, $portStudio, $portOther) @()
$res = Invoke-Tool 'pick' $f @('-List')
$json = @($res.out | Where-Object { $_ -like '{*' } | ForEach-Object { $_ | ConvertFrom-Json })
$sides = ($json | ForEach-Object { "$($_.side)=$($_.port)" }) -join ','
Check 'picks only ports that answered WHO' (($res.rc -eq 0) -and ($sides -eq 'L=COM13,R=COM14' -or $sides -eq 'R=COM14,L=COM13') -and -not ($res.log -contains 'WHO COM7') -and -not ($res.log | Where-Object { $_ -like 'BOOT*' })) $res

# refuses when a XIAO-SENSE drive already exists
$f = New-Fake 'drive' @($portL, $portR) @('E:')
$res = Invoke-Tool 'drive' $f @('-LeftUf2', $uf2L, '-RightUf2', $uf2R)
Check 'refuses when a XIAO-SENSE drive already exists' (($res.rc -eq 3) -and -not ($res.log | Where-Object { $_ -like 'BOOT*' })) $res

# stops before left when right does not come back
$portRgone = Port 'COM14' 'AF40 R 1' $true $false
$f = New-Fake 'noback' @($portL, $portRgone) @()
$res = Invoke-Tool 'noback' $f @('-LeftUf2', $uf2L, '-RightUf2', $uf2R)
Check 'stops before left when right does not come back' (($res.rc -eq 4) -and ($res.log -contains 'BOOT COM14') -and -not ($res.log -contains 'BOOT COM13')) $res

# flashes right then left
$f = New-Fake 'ok' @($portL, $portR, $portStudio) @()
$res = Invoke-Tool 'ok' $f @('-LeftUf2', $uf2L, '-RightUf2', $uf2R)
$order = (Idx $res 'BOOT COM14') -lt (Idx $res "COPY $uf2R") -and (Idx $res "COPY $uf2R") -lt (Idx $res 'BOOT COM13') -and (Idx $res 'BOOT COM13') -lt (Idx $res "COPY $uf2L")
Check 'flashes right then left' (($res.rc -eq 0) -and ((Idx $res 'BOOT COM14') -ge 0) -and $order -and -not ($res.log -contains 'BOOT COM15')) $res

# refuses when two ports claim the same side
$portR2 = Port 'COM16' 'AF40 R 1'
$f = New-Fake 'dup' @($portL, $portR, $portR2) @()
$res = Invoke-Tool 'dup' $f @('-LeftUf2', $uf2L, '-RightUf2', $uf2R)
Check 'refuses when two ports claim the same side' (($res.rc -eq 2) -and -not ($res.log | Where-Object { $_ -like 'BOOT*' })) $res

# refuses when a side is missing
$f = New-Fake 'missing' @($portR) @()
$res = Invoke-Tool 'missing' $f @('-LeftUf2', $uf2L, '-RightUf2', $uf2R)
Check 'refuses when a side is missing' (($res.rc -eq 2) -and -not ($res.log | Where-Object { $_ -like 'BOOT*' })) $res

# stops when the bootloader drive never appears
$portRstuck = Port 'COM14' 'AF40 R 1' $false $true
$f = New-Fake 'nodrive' @($portL, $portRstuck) @()
$res = Invoke-Tool 'nodrive' $f @('-LeftUf2', $uf2L, '-RightUf2', $uf2R)
Check 'stops when the bootloader drive never appears' (($res.rc -eq 3) -and -not ($res.log -contains 'BOOT COM13') -and -not ($res.log | Where-Object { $_ -like 'COPY*' })) $res

Remove-Item -Recurse -Force $tmp
Write-Output "af40-flash.ps1: $($script:pass) passed, $($script:fail) failed"
if ($script:fail -ne 0) { exit 1 }
