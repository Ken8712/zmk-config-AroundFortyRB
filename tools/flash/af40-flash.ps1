# AroundForty RB: flash both halves over USB without pressing keys (gpd side).
#   af40-flash.ps1 -List                              list ports that answer "AF40 WHO"
#   af40-flash.ps1 -LeftUf2 <path> -RightUf2 <path>   flash right, then left, one at a time
# Protocol (firmware module af40_cmd): one line ending in "\n".
#   "AF40 WHO"  -> "AF40 L 1" / "AF40 R 1"
#   "AF40 BOOT" -> "AF40 OK", then reboot into the UF2 bootloader (drive XIAO-SENSE)
# Only USB VID 1D50 / PID 615E ports are opened, and BOOT goes only to a port that answered WHO
# (the right half also has a ZMK Studio port that never answers).
# Exit: 0 done / 2 ports missing or ambiguous / 3 bootloader drive problem / 4 did not come back.
# If a half does not come back: double-press reset and copy the previous uf2 by hand.
# ASCII only: Windows PowerShell 5.1 reads BOM-less files as ANSI.
[CmdletBinding()]
param(
  [switch]$List,
  [string]$LeftUf2,
  [string]$RightUf2,
  [int]$DriveTimeoutSec = 20,
  [int]$GoneTimeoutSec = 30,
  [int]$BackTimeoutSec = 30,
  [string]$Fake,      # tests only: JSON describing fake ports and drives
  [string]$FakeLog    # tests only: actions are appended here
)
$ErrorActionPreference = 'Stop'
$PnpPattern = 'USB\VID_1D50&PID_615E*'
$DriveLabel = 'XIAO-SENSE'

# ---------- device layer (real or fake) ----------
$script:fakeState = $null
if ($Fake) {
  $script:fakeState = Get-Content -Raw -Path $Fake | ConvertFrom-Json
  foreach ($p in $script:fakeState.ports) { $p | Add-Member -NotePropertyName present -NotePropertyValue $true }
  $script:fakeDriveList = New-Object System.Collections.ArrayList
  foreach ($d in @($script:fakeState.drives)) { if ($d) { [void]$script:fakeDriveList.Add(@{ letter = $d; port = $null }) } }
}
function Write-FakeLog($line) { if ($FakeLog) { Add-Content -Path $FakeLog -Value $line } }

function Get-CandidatePorts {
  if ($script:fakeState) {
    return @($script:fakeState.ports | Where-Object { $_.present -and $_.pnp -like $PnpPattern } | ForEach-Object { $_.port })
  }
  $ports = @()
  foreach ($d in Get-CimInstance Win32_PnPEntity) {
    if ($d.PNPDeviceID -like $PnpPattern -and $d.Name -match '\((COM\d+)\)') { $ports += $Matches[1] }
  }
  return $ports
}

function Send-Line([string]$port, [string]$line, [int]$waitMs) {
  # returns the lines read back within $waitMs (empty on error)
  if ($script:fakeState) {
    $p = $script:fakeState.ports | Where-Object { $_.port -eq $port } | Select-Object -First 1
    Write-FakeLog ("{0} {1}" -f ($line -replace '^AF40 ', ''), $port)
    if (-not $p -or -not $p.present -or -not $p.who) { return @() }
    if ($line -eq 'AF40 WHO') { return @($p.who) }
    if ($line -eq 'AF40 BOOT') {
      if ($p.boots) { $p.present = $false; [void]$script:fakeDriveList.Add(@{ letter = 'F:'; port = $p }) }
      return @('AF40 OK')
    }
    return @()
  }
  $sp = New-Object System.IO.Ports.SerialPort $port, 115200
  $sp.DtrEnable = $true; $sp.ReadTimeout = 100; $sp.NewLine = "`n"
  $got = @()
  try {
    $sp.Open(); $sp.DiscardInBuffer(); $sp.Write("$line`n")
    $until = (Get-Date).AddMilliseconds($waitMs)
    while ((Get-Date) -lt $until) {
      try { $got += $sp.ReadLine().TrimEnd("`r") } catch [System.TimeoutException] { }
    }
  } catch { } finally { try { $sp.Close() } catch { } }
  return $got
}

function Get-Halves {
  # @{ L = @(ports); R = @(ports) } for ports that answered WHO
  $h = @{ L = @(); R = @() }
  foreach ($port in Get-CandidatePorts) {
    foreach ($ans in (Send-Line $port 'AF40 WHO' 500)) {
      if ($ans -match '^AF40 ([LR]) (\d+)$') { $h[$Matches[1]] += $port; break }
    }
  }
  return $h
}

function Get-XiaoDrives {
  if ($script:fakeState) { return @($script:fakeDriveList | ForEach-Object { $_.letter }) }
  return @(Get-CimInstance Win32_LogicalDisk -Filter "VolumeName='$DriveLabel'" | ForEach-Object { $_.DeviceID })
}

function Copy-Uf2([string]$uf2, [string]$drive) {
  if ($script:fakeState) {
    Write-FakeLog "COPY $uf2"
    $d = $script:fakeDriveList | Where-Object { $_.letter -eq $drive } | Select-Object -First 1
    [void]$script:fakeDriveList.Remove($d)
    if ($d.port -and $d.port.returns) { $d.port.present = $true }
    return
  }
  if (-not (Test-Path "$drive\INFO_UF2.TXT")) { throw "no INFO_UF2.TXT on $drive" }
  # the drive vanishes when the copy completes; an error at that moment is expected
  try { Copy-Item -LiteralPath $uf2 -Destination "$drive\" } catch { Write-Host "copy ended with: $($_.Exception.Message)" }
}

function Wait-Until([int]$sec, [scriptblock]$cond) {
  $until = (Get-Date).AddSeconds($sec)
  do { $v = & $cond; if ($v) { return $v }; Start-Sleep -Milliseconds 200 } while ((Get-Date) -lt $until)
  return $null
}

# ---------- main ----------
function Stop-With([int]$code, [string]$msg) { Write-Host "STOP ($code): $msg"; exit $code }

$halves = Get-Halves
if ($List) {
  foreach ($s in 'L', 'R') { foreach ($p in $halves[$s]) { Write-Output (@{ side = $s; port = $p } | ConvertTo-Json -Compress) } }
  exit 0
}
if (-not $LeftUf2 -or -not $RightUf2) { Stop-With 2 'need -List, or both -LeftUf2 and -RightUf2' }
$LeftUf2 = (Resolve-Path -LiteralPath $LeftUf2).Path
$RightUf2 = (Resolve-Path -LiteralPath $RightUf2).Path
foreach ($s in 'L', 'R') {
  if ($halves[$s].Count -ne 1) { Stop-With 2 ("side {0}: {1} port(s) answered WHO (need exactly 1): {2}" -f $s, $halves[$s].Count, ($halves[$s] -join ',')) }
}

foreach ($step in @(@{ side = 'R'; uf2 = $RightUf2 }, @{ side = 'L'; uf2 = $LeftUf2 })) {
  $side = $step.side
  $port = (Get-Halves)[$side]
  if ($port.Count -ne 1) { Stop-With 2 "side ${side}: port not found before BOOT" }
  $port = $port[0]
  if ((Get-XiaoDrives).Count -ne 0) { Stop-With 3 "a $DriveLabel drive already exists; unplug it first" }
  Write-Host "[$side] BOOT on $port"
  [void](Send-Line $port 'AF40 BOOT' 300)
  $drive = Wait-Until $DriveTimeoutSec { $d = @(Get-XiaoDrives); if ($d.Count -eq 1) { $d[0] } }
  if (-not $drive) { Stop-With 3 "[$side] $DriveLabel drive did not appear within $DriveTimeoutSec s" }
  Write-Host "[$side] copy $($step.uf2) -> $drive"
  try { Copy-Uf2 $step.uf2 $drive } catch { Stop-With 3 "[$side] $($_.Exception.Message)" }
  $gone = Wait-Until $GoneTimeoutSec { if ((Get-XiaoDrives).Count -eq 0) { $true } }
  if (-not $gone) { Stop-With 3 "[$side] $DriveLabel drive did not go away within $GoneTimeoutSec s" }
  $back = Wait-Until $BackTimeoutSec { $h = Get-Halves; if ($h[$side].Count -eq 1) { $h[$side][0] } }
  if (-not $back) { Stop-With 4 "[$side] did not answer WHO within $BackTimeoutSec s after flashing (recover: double-press reset, copy the previous uf2)" }
  Write-Host "[$side] back on $back"
}
Write-Host 'DONE: right and left flashed'
exit 0
