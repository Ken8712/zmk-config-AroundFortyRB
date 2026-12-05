# Tests for tools/flash/af40-flash.ps1 using its -Fake mode (no hardware).
# The fake replaces only the raw device layer (PnP entities, logical disks, file checks, serial I/O);
# filtering, matching and the flashing sequence run through the real code.
# Run: powershell -NoProfile -ExecutionPolicy Bypass -File tests/flash/test_flash.ps1
# (ASCII only: Windows PowerShell 5.1 reads BOM-less files as ANSI. Variable names are
#  case-insensitive in PowerShell: never reuse a name that differs only by case.)
$ErrorActionPreference = 'Stop'
$tool = Join-Path $PSScriptRoot '..\..\tools\flash\af40-flash.ps1'
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("af40-test-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $tmp | Out-Null
$uf2Left = Join-Path $tmp 'left.uf2';  Set-Content -Path $uf2Left -Value 'L'
$uf2Right = Join-Path $tmp 'right.uf2'; Set-Content -Path $uf2Right -Value 'R'
$script:lockDir = Join-Path $tmp 'lock'
$script:pass = 0; $script:fail = 0

function New-Fake($name, $devices, $disks) {
  $path = Join-Path $tmp "$name.json"
  (@{ devices = @($devices); disks = @($disks) } | ConvertTo-Json -Depth 5) | Set-Content -Path $path
  return $path
}
# one serial device as Win32_PnPEntity would show it, plus how the fake firmware behaves
function Dev($com, $who, [hashtable]$opt = @{}) {
  $d = @{ PNPDeviceID = "USB\VID_1D50&PID_615E&MI_02\6&1&$com"; Name = "USB Serial Device ($com)"; com = $com
          who = $who; boots = $true; info = $true; leaves = $true; returns = $true }
  foreach ($k in $opt.Keys) { $d[$k] = $opt[$k] }
  return $d
}
function Invoke-Tool($name, $fake, [string[]]$toolArgs) {
  $log = Join-Path $tmp "$name.log"
  $ErrorActionPreference = 'Continue'   # the tool's stderr must not abort the test run
  $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tool @toolArgs -Fake $fake -FakeLog $log `
           -DriveTimeoutSec 1 -GoneTimeoutSec 1 -BackTimeoutSec 1 -LockDir $script:lockDir 2>&1
  $code = $LASTEXITCODE
  $lines = @(); if (Test-Path $log) { $lines = @(Get-Content $log) }
  return @{ rc = $code; out = @($out | ForEach-Object { "$_" }); log = $lines }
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
function Has($res, $pattern) { return [bool]($res.log | Where-Object { $_ -like $pattern }) }
function OutIdx($res, $pattern) { for ($i = 0; $i -lt $res.out.Count; $i++) { if ($res.out[$i] -like $pattern) { return $i } }; return -1 }
function Said($res, $pattern) { return [bool]($res.out | Where-Object { $_ -like $pattern }) }
$flashArgs = @('-LeftUf2', $uf2Left, '-RightUf2', $uf2Right)

$devLeft = Dev 'COM13' 'AF40 L 1'
$devRight = Dev 'COM14' 'AF40 R 1'
$devStudio = Dev 'COM15' $null
$devOther = Dev 'COM7' 'AF40 L 1' @{ PNPDeviceID = 'USB\VID_2886&PID_8045\1' }
$stick = @{ DeviceID = 'E:'; VolumeName = 'USBSTICK' }

# picks only ports that answered WHO
$res = Invoke-Tool 'pick' (New-Fake 'pick' @($devLeft, $devRight, $devStudio, $devOther) @()) @('-List')
$json = @($res.out | Where-Object { $_ -like '{*' } | ForEach-Object { $_ | ConvertFrom-Json })
$sides = ($json | ForEach-Object { "$($_.side)=$($_.port)" }) -join ','
Check 'picks only ports that answered WHO' (($res.rc -eq 0) -and ($sides -eq 'L=COM13,R=COM14') -and -not (Has $res 'WHO COM7') -and -not (Has $res 'BOOT*')) $res

# -List fails when a half is missing
$res = Invoke-Tool 'listmissing' (New-Fake 'listmissing' @($devRight) @()) @('-List')
Check '-List fails when a half is missing' ($res.rc -eq 2) $res

# ignores a reply in the wrong case or with another protocol version
$devOdd = Dev 'COM13' 'af40 l 1'
$devV2 = Dev 'COM14' 'AF40 R 2'
$res = Invoke-Tool 'odd' (New-Fake 'odd' @($devOdd, $devV2) @()) @('-List')
Check 'ignores a reply in the wrong case or another version' (($res.rc -eq 2) -and -not ($res.out | Where-Object { $_ -like '{*' })) $res

# refuses when a XIAO-SENSE drive already exists
$res = Invoke-Tool 'drive' (New-Fake 'drive' @($devLeft, $devRight) @(@{ DeviceID = 'E:'; VolumeName = 'XIAO-SENSE' })) $flashArgs
Check 'refuses when a XIAO-SENSE drive already exists' (($res.rc -eq 3) -and -not (Has $res 'BOOT*')) $res

# never copies to a drive with another name
$devRightNoDrive = Dev 'COM14' 'AF40 R 1' @{ boots = $false }
$res = Invoke-Tool 'stick' (New-Fake 'stick' @($devLeft, $devRightNoDrive) @($stick)) $flashArgs
Check 'never copies to a drive with another name' (($res.rc -eq 5) -and -not (Has $res 'COPY*')) $res

# stops when the bootloader drive never appears (right is stuck, left untouched, status says so)
$res = Invoke-Tool 'nodrive' (New-Fake 'nodrive' @($devLeft, $devRightNoDrive) @()) $flashArgs
Check 'stops when the bootloader drive never appears' (($res.rc -eq 5) -and -not (Has $res 'BOOT COM13') -and -not (Has $res 'COPY*') -and (Said $res 'STATUS R=in-progress L=not-started*')) $res

# does not copy to a XIAO-SENSE drive without INFO_UF2.TXT
$devRightNoInfo = Dev 'COM14' 'AF40 R 1' @{ info = $false }
$res = Invoke-Tool 'noinfo' (New-Fake 'noinfo' @($devLeft, $devRightNoInfo) @()) $flashArgs
Check 'does not copy without INFO_UF2.TXT' (($res.rc -eq 5) -and -not (Has $res 'COPY*')) $res

# stops when the drive does not go away after the copy
$devRightStays = Dev 'COM14' 'AF40 R 1' @{ leaves = $false }
$res = Invoke-Tool 'stays' (New-Fake 'stays' @($devLeft, $devRightStays) @()) $flashArgs
Check 'stops when the drive does not go away' (($res.rc -eq 5) -and -not (Has $res 'BOOT COM13')) $res

# stops before left when right does not come back
$devRightGone = Dev 'COM14' 'AF40 R 1' @{ returns = $false }
$res = Invoke-Tool 'noback' (New-Fake 'noback' @($devLeft, $devRightGone) @()) $flashArgs
Check 'stops before left when right does not come back' (($res.rc -eq 4) -and (Has $res 'BOOT COM14') -and -not (Has $res 'BOOT COM13') -and (Said $res 'STATUS R=in-progress L=not-started*')) $res

# a failure on the left reports that the right is already done
$devLeftNoDrive = Dev 'COM13' 'AF40 L 1' @{ boots = $false }
$res = Invoke-Tool 'leftfail' (New-Fake 'leftfail' @($devLeftNoDrive, $devRight) @()) $flashArgs
Check 'a failure on the left reports right done' (($res.rc -eq 5) -and (Said $res 'STATUS R=done L=in-progress*')) $res

# BOOT answered AF40 NG on the right: stop at once with 5, no drive wait, nothing copied, both not-started
$devRightNg = Dev 'COM14' 'AF40 R 1' @{ ng = $true }
$res = Invoke-Tool 'ngright' (New-Fake 'ngright' @($devLeft, $devRightNg) @()) $flashArgs
Check 'AF40 NG on the right stops with 5 at once' (($res.rc -eq 5) -and (Has $res 'BOOT COM14') -and -not (Has $res 'BOOT COM13') -and -not (Has $res 'COPY*') -and (Said $res '*answered AF40 NG*') -and -not (Said $res '*not acknowledged*') -and -not (Said $res '*did not appear*') -and (Said $res 'STATUS R=not-started L=not-started*')) $res

# right done, then AF40 NG on the left: 5, right stays done, left not-started
$devLeftNg = Dev 'COM13' 'AF40 L 1' @{ ng = $true }
$res = Invoke-Tool 'ngleft' (New-Fake 'ngleft' @($devLeftNg, $devRight) @()) $flashArgs
Check 'AF40 NG on the left after right done' (($res.rc -eq 5) -and (Has $res 'BOOT COM13') -and (Has $res "COPY $uf2Right F:") -and -not (Has $res "COPY $uf2Left*") -and (Said $res 'STATUS R=done L=not-started*')) $res

# flashes right then left
$res = Invoke-Tool 'ok' (New-Fake 'ok' @($devLeft, $devRight, $devStudio) @($stick)) $flashArgs
$order = ((Idx $res 'BOOT COM14') -lt (Idx $res "COPY $uf2Right F:")) -and ((Idx $res "COPY $uf2Right F:") -lt (Idx $res 'BOOT COM13')) -and ((Idx $res 'BOOT COM13') -lt (Idx $res "COPY $uf2Left F:"))
Check 'BOOT waits for the acknowledgement' ((Said $res '[[]R[]] BOOT acknowledged*') -and (Said $res '[[]L[]] BOOT acknowledged*')) $res
Check 'flashes right then left' (($res.rc -eq 0) -and ((Idx $res 'BOOT COM14') -ge 0) -and $order -and -not (Has $res 'BOOT COM15') -and (Said $res 'STATUS R=done L=done*')) $res

# refuses when two ports claim the same side
$devRight2 = Dev 'COM16' 'AF40 R 1'
$res = Invoke-Tool 'dup' (New-Fake 'dup' @($devLeft, $devRight, $devRight2) @()) $flashArgs
Check 'refuses when two ports claim the same side' (($res.rc -eq 2) -and -not (Has $res 'BOOT*')) $res

# checks the arguments before touching any port
$res = Invoke-Tool 'args' (New-Fake 'args' @($devLeft, $devRight) @()) @('-LeftUf2', $uf2Left)
Check 'checks arguments before touching any port' (($res.rc -eq 2) -and ($res.log.Count -eq 0)) $res

# prints INFO_UF2.TXT lines before the copy
$devRightInfo = Dev 'COM14' 'AF40 R 1' @{ infoText = @('UF2 Bootloader 0.9.0', 'SoftDevice: S140 7.3.0') }
$res = Invoke-Tool 'info' (New-Fake 'info' @($devLeft, $devRightInfo) @()) $flashArgs
Check 'prints INFO_UF2 lines before copy' (((OutIdx $res 'INFO SoftDevice: S140 7.3.0') -ge 0) -and ((OutIdx $res 'INFO UF2 Bootloader 0.9.0') -ge 0) -and ((OutIdx $res 'INFO SoftDevice: S140 7.3.0') -lt (OutIdx $res '[[]R[]] copy *')) -and ((OutIdx $res '[[]R[]] copy *') -ge 0) -and ($res.rc -eq 0)) $res

# refuses a drive when the side's own port still answers (the drive may belong to the other half)
$devRightStill = Dev 'COM14' 'AF40 R 1' @{ stays = $true }
$res = Invoke-Tool 'still' (New-Fake 'still' @($devLeft, $devRightStill) @()) $flashArgs
Check 'refuses drive when own port still answers' (($res.rc -eq 5) -and -not (Has $res 'COPY*') -and (Said $res 'STATUS R=in-progress L=not-started*')) $res

# the left step also checks that right still answers: right goes silent once COM13 got BOOT -> stop before copying left
$devRightMute = Dev 'COM14' 'AF40 R 1' @{ muteAfterBoot = 'COM13' }
$res = Invoke-Tool 'leftsym' (New-Fake 'leftsym' @($devLeft, $devRightMute) @()) $flashArgs
Check 'left step stops when right stopped answering' (($res.rc -eq 5) -and (Has $res 'BOOT COM13') -and -not (Has $res "COPY $uf2Left*") -and (Said $res 'STATUS R=done L=in-progress*')) $res

# -List also respects the lock; the message shows the age and a hint
New-Item -ItemType Directory -Path $script:lockDir -Force | Out-Null
$lockPath = Join-Path $script:lockDir 'lock'
Set-Content -Path $lockPath -Value 'pid=1 time=x'
$res = Invoke-Tool 'listlock' (New-Fake 'listlock' @($devLeft, $devRight) @()) @('-List')
Check '-List exits 7 while locked and opens nothing' (($res.rc -eq 7) -and ($res.log.Count -eq 0) -and (Said $res '*min old*delete*')) $res
Remove-Item -Force $lockPath
$res = Invoke-Tool 'listfree' (New-Fake 'listfree' @($devLeft, $devRight) @()) @('-List')
Check '-List releases the lock' (($res.rc -eq 0) -and -not (Test-Path $lockPath)) $res

# a second run while locked exits 7 without touching anything
New-Item -ItemType Directory -Path $script:lockDir -Force | Out-Null
New-Item -ItemType File -Path (Join-Path $script:lockDir 'lock') | Out-Null
$res = Invoke-Tool 'locked' (New-Fake 'locked' @($devLeft, $devRight) @()) $flashArgs
Check 'second run while locked exits 7' (($res.rc -eq 7) -and -not (Has $res 'BOOT*') -and (Test-Path (Join-Path $script:lockDir 'lock'))) $res
# a stale lock (older than 30 minutes) is removed and the run goes on; the lock is removed at the end
(Get-Item (Join-Path $script:lockDir 'lock')).LastWriteTime = (Get-Date).AddMinutes(-40)
$res = Invoke-Tool 'stale' (New-Fake 'stale' @($devLeft, $devRight) @()) $flashArgs
Check 'a stale lock is taken over and removed at the end' (($res.rc -eq 0) -and -not (Test-Path (Join-Path $script:lockDir 'lock'))) $res
# the lock is removed after a failure too
$res = Invoke-Tool 'lockfail' (New-Fake 'lockfail' @($devLeft, $devRightNoDrive) @()) $flashArgs
Check 'the lock is removed after a failure' (($res.rc -eq 5) -and -not (Test-Path (Join-Path $script:lockDir 'lock'))) $res

Remove-Item -Recurse -Force $tmp
Write-Output "af40-flash.ps1: $($script:pass) passed, $($script:fail) failed"
if ($script:fail -ne 0) { exit 1 }
