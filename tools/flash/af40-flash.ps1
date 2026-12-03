# AroundForty RB: flash both halves over USB without pressing keys (gpd side).
#   af40-flash.ps1 -List                              list ports that answer "AF40 WHO" (exit 2 unless one L and one R)
#   af40-flash.ps1 -LeftUf2 <path> -RightUf2 <path>   flash right, then left, one at a time
# Protocol (firmware module af40_cmd): one line ending in "\n".
#   "AF40 WHO"  -> "AF40 L 1" / "AF40 R 1"
#   "AF40 BOOT" -> "AF40 OK", then reboot into the UF2 bootloader (drive XIAO-SENSE with INFO_UF2.TXT)
#                  or "AF40 NG" (the boot mode could not be set): the half does NOT reboot, nothing is written
# Only USB VID 1D50 / PID 615E ports are opened, and BOOT goes only to a port that answered WHO.
# The right half also has a ZMK Studio port: it never answers, and its framing discards bytes until SOF (0xAB).
# Exit:
#   0 done (both halves answered WHO again)
#   1 nothing flashed: the lock folder/file could not be created, or an unexpected error before BOOT
#   2 nothing flashed: bad arguments, or not exactly one L and one R port
#   3 nothing flashed: a XIAO-SENSE drive already exists
#   4 a half did not answer WHO after flashing
#   5 stopped after a BOOT was sent (answered AF40 NG / drive did not appear / no INFO_UF2.TXT / copy failed / drive stayed / error)
#   7 nothing done: another run (also -List) holds the lock (%LOCALAPPDATA%\af40-flash\lock; one older than 30 min is taken over)
# After any BOOT a line "STATUS R=<state> L=<state>" is printed (not-started / in-progress / done).
# Recovery for a half left in-progress: double-press its reset, copy the previous uf2 onto XIAO-SENSE by hand.
# ASCII only: Windows PowerShell 5.1 reads BOM-less files as ANSI.
# Variable names are case-insensitive in PowerShell: never reuse a name that differs only by case.
[CmdletBinding()]
param(
  [switch]$List,
  [string]$LeftUf2,
  [string]$RightUf2,
  [int]$DriveTimeoutSec = 60,
  [int]$GoneTimeoutSec = 30,
  [int]$BackTimeoutSec = 30,
  [string]$LockDir,   # tests only: folder for the lock file (default %LOCALAPPDATA%\af40-flash)
  [string]$Fake,      # tests only: JSON describing raw fake devices and disks
  [string]$FakeLog    # tests only: actions are appended here
)
$ErrorActionPreference = 'Stop'
$PnpPattern = 'USB\VID_1D50&PID_615E*'
$DriveLabel = 'XIAO-SENSE'

# ---------- raw device layer (real, or fake for tests) ----------
$script:fakeState = $null
if ($Fake) {
  $script:fakeState = Get-Content -Raw -Path $Fake | ConvertFrom-Json
  foreach ($dev in @($script:fakeState.devices)) { $dev | Add-Member -NotePropertyName present -NotePropertyValue $true }
  $script:fakeBooted = @()
  $script:fakeDisks = New-Object System.Collections.ArrayList
  foreach ($disk in @($script:fakeState.disks)) {
    if ($disk) { [void]$script:fakeDisks.Add([pscustomobject]@{ DeviceID = $disk.DeviceID; VolumeName = $disk.VolumeName; info = $true; dev = $null }) }
  }
}
function Write-FakeLog($line) { if ($FakeLog) { Add-Content -Path $FakeLog -Value $line } }

function Get-RawPnp {
  if ($script:fakeState) { return @($script:fakeState.devices | Where-Object { $_.present }) }
  return @(Get-CimInstance Win32_PnPEntity)
}
function Get-RawDisks {
  if ($script:fakeState) { return @($script:fakeDisks) }
  return @(Get-CimInstance Win32_LogicalDisk)
}
function Test-Uf2Info([string]$drive) {
  if ($script:fakeState) { return [bool](($script:fakeDisks | Where-Object { $_.DeviceID -eq $drive } | Select-Object -First 1).info) }
  return (Test-Path -LiteralPath "$drive\INFO_UF2.TXT")
}
function Get-Uf2InfoLines([string]$drive) {
  if ($script:fakeState) {
    $disk = $script:fakeDisks | Where-Object { $_.DeviceID -eq $drive } | Select-Object -First 1
    if ($disk.dev -and $disk.dev.infoText) { return @($disk.dev.infoText | ForEach-Object { "$_" }) }
    return @()
  }
  return @(Get-Content -LiteralPath "$drive\INFO_UF2.TXT")
}
function Copy-Raw([string]$uf2, [string]$drive) {
  if ($script:fakeState) {
    Write-FakeLog "COPY $uf2 $drive"
    $disk = $script:fakeDisks | Where-Object { $_.DeviceID -eq $drive } | Select-Object -First 1
    if ($disk.dev -and $disk.dev.leaves) {
      [void]$script:fakeDisks.Remove($disk)
      if ($disk.dev.returns) { $disk.dev.present = $true }
    }
    return
  }
  Copy-Item -LiteralPath $uf2 -Destination "$drive\"
}
function Send-Raw([string]$port, [string]$line, [bool]$read, [string[]]$stopAt = @()) {
  # sends "\n<line>\n" (the leading newline flushes any half line left in the firmware's parser)
  # returns the lines read back within 500 ms when $read (stops early at a line equal to one of $stopAt)
  # Never close right after Write: closing may drop bytes not yet sent (BOOT was lost that way, 2026-12-02)
  if ($script:fakeState) {
    Write-FakeLog ("{0} {1}" -f ($line -replace '^AF40 ', ''), $port)
    $dev = $script:fakeState.devices | Where-Object { $_.com -eq $port -and $_.present } | Select-Object -First 1
    if (-not $dev -or -not $dev.who) { return @() }
    if ($dev.muteAfterBoot -and ($script:fakeBooted -contains $dev.muteAfterBoot)) { return @() }   # tests only
    if ($line -eq 'AF40 WHO') { return @($dev.who) }
    if ($line -eq 'AF40 BOOT' -and $dev.boots) {
      if ($dev.ng) {   # tests only: the firmware could not set the boot mode; it stays up and shows no drive
        $script:fakeBooted += $port
        if ($read) { return @('AF40 NG') } else { return @() }
      }
      if (-not $dev.stays) { $dev.present = $false }
      $script:fakeBooted += $port
      if ($read) { $ack = @('AF40 OK') } else { $ack = @() }
      [void]$script:fakeDisks.Add([pscustomobject]@{ DeviceID = 'F:'; VolumeName = $DriveLabel; info = $dev.info; dev = $dev })
      return $ack
    }
    return @()
  }
  $sp = New-Object System.IO.Ports.SerialPort $port, 115200
  $sp.DtrEnable = $true; $sp.ReadTimeout = 100; $sp.WriteTimeout = 500; $sp.NewLine = "`n"
  $got = @()
  try {
    $sp.Open()
    # the port vanishes when the half reboots; keep the finalizer away from the dead stream
    [GC]::SuppressFinalize($sp.BaseStream)
    $sp.DiscardInBuffer()
    $sp.Write("`n$line`n")
    if ($read) {
      $until = (Get-Date).AddMilliseconds(500)
      while ((Get-Date) -lt $until) {
        try {
          $one = ([string]$sp.ReadLine()).TrimEnd([char]13); $got += $one
          if ($stopAt -ccontains $one) { break }
        } catch [System.TimeoutException] { }
      }
    }
  } catch { } finally { try { $sp.Close() } catch { } }
  return $got
}

# ---------- logic (same code for real and fake) ----------
function Get-CandidatePorts {
  $ports = @()
  foreach ($d in Get-RawPnp) {
    if ([string]$d.PNPDeviceID -like $PnpPattern -and [string]$d.Name -match '\((COM\d+)\)') { $ports += $Matches[1] }
  }
  return $ports
}
function Get-Halves {
  $h = @{ L = @(); R = @() }
  foreach ($port in Get-CandidatePorts) {
    foreach ($ans in (Send-Raw $port 'AF40 WHO' $true)) {
      if ($ans -cmatch '^AF40 ([LR]) 1$') { $h[$Matches[1]] += $port; break }
    }
  }
  return $h
}
function Get-XiaoDrives { return @(Get-RawDisks | Where-Object { $_.VolumeName -eq $DriveLabel } | ForEach-Object { $_.DeviceID }) }
function Wait-Until([int]$sec, [scriptblock]$cond) {
  $until = (Get-Date).AddSeconds($sec)
  do { $v = & $cond; if ($v) { return $v }; Start-Sleep -Milliseconds 200 } while ((Get-Date) -lt $until)
  return $null
}

$script:state = [ordered]@{ R = 'not-started'; L = 'not-started' }
$script:booted = $false
$script:lockPath = $null
function Remove-Lock { if ($script:lockPath) { Remove-Item -LiteralPath $script:lockPath -Force -ErrorAction SilentlyContinue; $script:lockPath = $null } }
function Stop-With([int]$code, [string]$msg) {
  Write-Host "STOP ($code): $msg"
  Remove-Lock
  if ($script:booted) {
    Write-Host ("STATUS R={0} L={1}" -f $script:state.R, $script:state.L)
    Write-Host 'RECOVER: for a half that is in-progress, double-press its reset and copy the previous uf2 onto XIAO-SENSE'
  }
  exit $code
}

if (-not $List) {
  if (-not $LeftUf2 -or -not $RightUf2) { Stop-With 2 'need -List, or both -LeftUf2 and -RightUf2' }
  foreach ($f in $LeftUf2, $RightUf2) { if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { Stop-With 2 "no such file: $f" } }
  $LeftUf2 = (Resolve-Path -LiteralPath $LeftUf2).Path
  $RightUf2 = (Resolve-Path -LiteralPath $RightUf2).Path
}

if (-not $LockDir) { $LockDir = Join-Path $env:LOCALAPPDATA 'af40-flash' }
$lockFile = Join-Path $LockDir 'lock'
try { New-Item -ItemType Directory -Path $LockDir -Force -ErrorAction Stop | Out-Null } catch { Stop-With 1 "cannot create $LockDir : $($_.Exception.Message)" }
$got = $false
foreach ($try in 1, 2) {
  try {
    New-Item -ItemType File -Path $lockFile -ErrorAction Stop -Value ("pid={0} time={1}" -f $PID, (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')) | Out-Null
    $got = $true; break
  } catch {
    $errMsg = $_.Exception.Message
    $old = Get-Item -LiteralPath $lockFile -ErrorAction SilentlyContinue
    if (-not $old) { Stop-With 1 "cannot create the lock ${lockFile}: $errMsg" }
    if ($try -eq 1 -and $old.LastWriteTime -lt (Get-Date).AddMinutes(-30)) { Remove-Item -LiteralPath $lockFile -Force -ErrorAction SilentlyContinue }
    else {
      $ageMin = [int]((Get-Date) - $old.LastWriteTime).TotalMinutes
      Stop-With 7 "another run holds the lock ($lockFile, $ageMin min old); nothing done. If no run is active, delete $lockFile"
    }
  }
}
if (-not $got) { Stop-With 7 "could not take the lock ($lockFile); nothing done. If no run is active, delete $lockFile" }
$script:lockPath = $lockFile
try {
$halves = Get-Halves
if ($List) {
  foreach ($s in 'L', 'R') { foreach ($p in $halves[$s]) { Write-Output ([pscustomobject][ordered]@{ side = $s; port = $p } | ConvertTo-Json -Compress) } }
  if ($halves.L.Count -ne 1 -or $halves.R.Count -ne 1) { Stop-With 2 ("need exactly one L and one R port (L={0} R={1})" -f $halves.L.Count, $halves.R.Count) }
  exit 0
}
foreach ($s in 'L', 'R') {
  if ($halves[$s].Count -ne 1) { Stop-With 2 ("side {0}: {1} port(s) answered WHO (need exactly 1): {2}" -f $s, $halves[$s].Count, ($halves[$s] -join ',')) }
}

try {
  foreach ($step in @(@{ side = 'R'; uf2 = $RightUf2 }, @{ side = 'L'; uf2 = $LeftUf2 })) {
    $side = $step.side
    $ports = (Get-Halves)[$side]
    if ($ports.Count -ne 1) { Stop-With ($(if ($script:booted) { 5 } else { 2 })) "side ${side}: port not found before BOOT" }
    if ((Get-XiaoDrives).Count -ne 0) { Stop-With ($(if ($script:booted) { 5 } else { 3 })) "a $DriveLabel drive already exists; unplug it first" }
    Write-Host "[$side] BOOT on $($ports[0])"
    $script:booted = $true; $script:state[$side] = 'in-progress'
    $ack = @(Send-Raw $ports[0] 'AF40 BOOT' $true @('AF40 OK', 'AF40 NG'))
    if ($ack -ccontains 'AF40 NG') {
      # the firmware could not set the boot mode and did not reboot: the half is untouched, no drive will come
      $script:state[$side] = 'not-started'
      Stop-With 5 "[$side] answered AF40 NG: the boot mode could not be set; the half did not reboot; nothing copied"
    }
    if ($ack -ccontains 'AF40 OK') { Write-Host "[$side] BOOT acknowledged (AF40 OK)" } else { Write-Host "[$side] BOOT not acknowledged; waiting for the drive anyway" }
    $drive = Wait-Until $DriveTimeoutSec { $d = @(Get-XiaoDrives); if ($d.Count -eq 1) { $d[0] } }
    if (-not $drive) { Stop-With 5 "[$side] $DriveLabel drive did not appear within $DriveTimeoutSec s" }
    if (-not (Test-Uf2Info $drive)) { Stop-With 5 "[$side] $drive has no INFO_UF2.TXT; not copying" }
    # the drive must belong to this half: its own port is gone, and the other half still answers
    $after = Get-Halves
    if ($after[$side].Count -ne 0) { Stop-With 5 "[$side] its port still answers WHO after BOOT ($($after[$side] -join ',')); the drive may belong to the other half; not copying" }
    $otherSide = $(if ($side -eq 'R') { 'L' } else { 'R' })
    if ($after[$otherSide].Count -ne 1) { Stop-With 5 "[$side] the $otherSide half does not answer WHO now; the drive may be the $otherSide one; not copying" }
    foreach ($infoLine in (Get-Uf2InfoLines $drive)) { Write-Host "INFO $infoLine" }
    Write-Host "[$side] copy $($step.uf2) -> $drive"
    $copyError = $null
    # the drive vanishes when the copy completes; an error at that moment is expected
    try { Copy-Raw $step.uf2 $drive } catch { $copyError = $_.Exception.Message }
    $gone = Wait-Until $GoneTimeoutSec { if ((Get-XiaoDrives).Count -eq 0) { $true } }
    if (-not $gone) { Stop-With 5 ("[$side] $DriveLabel drive did not go away within $GoneTimeoutSec s" + $(if ($copyError) { "; copy error: $copyError" } else { '' })) }
    $back = Wait-Until $BackTimeoutSec { $h = Get-Halves; if ($h[$side].Count -eq 1) { $h[$side][0] } }
    if (-not $back) { Stop-With 4 "[$side] did not answer WHO within $BackTimeoutSec s after flashing" }
    $script:state[$side] = 'done'
    Write-Host "[$side] back on $back"
  }
} catch {
  Stop-With ($(if ($script:booted) { 5 } else { 1 })) "unexpected error: $($_.Exception.Message)"
}
Write-Host ("STATUS R={0} L={1}" -f $script:state.R, $script:state.L)
Write-Host 'DONE: right and left flashed'
exit 0
} finally { Remove-Lock }
