# Fan Control V288 integration. Requires explicitly identified header and temperature IDs.
[CmdletBinding(SupportsShouldProcess=$true)]
param(
    [Parameter(Mandatory=$true)][string]$ProfilePath,
    [Parameter(Mandatory=$true)][string]$PumpControlIdentifier,
    [Parameter(Mandatory=$true)][string[]]$OtherControlIdentifiers,
    [Parameter(Mandatory=$true)][string]$CpuTemperatureIdentifier,
    [Parameter(Mandatory=$true)][string]$GpuTemperatureIdentifier,
    [string]$BackupDirectory=(Join-Path $env:LOCALAPPDATA 'AsusRyujinFanControl\backups'),
    [string]$FanControlExecutable
)
$ErrorActionPreference='Stop'
$profile=Get-Content -LiteralPath $ProfilePath -Raw | ConvertFrom-Json
if([string]$profile.__VERSION__ -ne '288') { throw 'Only the V288 profile schema has been tested.' }
if($PumpControlIdentifier -in $OtherControlIdentifiers) { throw 'Pump must not also be an ordinary fan.' }
$ids=@($OtherControlIdentifiers)+@($PumpControlIdentifier)
if(@($ids | Select-Object -Unique).Count -ne $ids.Count) { throw 'Control IDs must be unique.' }
foreach($id in $ids) {
    if(@($profile.FanControl.Controls | Where-Object Identifier -EQ $id).Count -ne 1) { throw "Control missing or ambiguous: $id" }
}
foreach($id in @($CpuTemperatureIdentifier,$GpuTemperatureIdentifier)) {
    if($id -notin @($profile.FanControl.TemperatureSensors.Identifier)) { throw "Temperature ID absent from profile: $id" }
}
$names=@('ASUS AIO CPU case','ASUS AIO GPU case','ASUS AIO case maximum','ASUS AIO pump maximum75')
$h=@{ResponseTimeUp=2;ResponseTimeDown=15;HysteresisValueUp=2;HysteresisValueDown=3;IgnoreHysteresisAtLimits=$true}
function New-Curve($Name,$Sensor,$Points,$Maximum) {
    [pscustomobject]@{Name=$Name;IsHidden=$false;CommandMode=0;SelectedTempSource=@{Identifier=$Sensor};Points=$Points;MaximumTemperature=120;MinimumTemperature=20;MaximumCommand=$Maximum;HysteresisConfig=$h}
}
$profile.FanControl.FanCurves=@($profile.FanControl.FanCurves | Where-Object Name -NotIn $names)
$profile.FanControl.FanCurves+=New-Curve $names[0] $CpuTemperatureIdentifier @('30,60','60,60','70,75','80,100','95,100') 100
$profile.FanControl.FanCurves+=New-Curve $names[1] $GpuTemperatureIdentifier @('30,60','55,60','65,75','78,100','95,100') 100
$profile.FanControl.FanCurves+=[pscustomobject]@{Name=$names[2];IsHidden=$false;CommandMode=0;SelectedFanCurves=@(@{Name=$names[0]},@{Name=$names[1]});SelectedMixFunction=0}
$profile.FanControl.FanCurves+=New-Curve $names[3] $CpuTemperatureIdentifier @('30,60','60,60','70,70','80,75','95,75') 75
foreach($control in @($profile.FanControl.Controls | Where-Object Identifier -In $ids)) {
    $pump=$control.Identifier -eq $PumpControlIdentifier
    $control.Enable=$true; $control.ManualControl=$false; $control.ForceApply=$true
    $control.SelectedFanCurve=@{Name=if($pump){$names[3]}else{$names[2]}}
    $control.MinimumPercent=60; $control.MaximumPercent=if($pump){75}else{100}
    $control.ManualControlValue=if($pump){75}else{100}
    $control.SelectedStart=60; $control.SelectedStop=0; $control.SelectedOffset=0
    $control.SelectedCommandStepUp=10; $control.SelectedCommandStepDown=2
}
if($PSCmdlet.ShouldProcess($ProfilePath,'Back up profile and save pump60-75%, other selected fans60-100% automatic curves')) {
    $source=(Resolve-Path -LiteralPath $ProfilePath).Path
    $backup=Join-Path $BackupDirectory ((Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    & robocopy (Split-Path -Parent $source) $backup (Split-Path -Leaf $source) /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
    if($LASTEXITCODE -ge 8) { throw 'Profile backup failed; no profile write performed.' }
    $profile | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $source -Encoding UTF8
    if($FanControlExecutable) {
        $null=Start-Process -FilePath $FanControlExecutable -WorkingDirectory (Split-Path -Parent $FanControlExecutable) -ArgumentList ('-c "'+$source+'" -w') -WindowStyle Hidden -PassThru
    }
    [pscustomobject]@{ProfileSaved=$true;Backup=$backup;PumpMaximumPercent=75;LiveOutputVerified=$false}
}
