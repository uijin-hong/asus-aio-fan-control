# Hardware-free tests. No installed HID library, elevated token, or cooler required.
$ErrorActionPreference='Stop'
$repo=Split-Path -Parent $PSScriptRoot
$checks=0
function Assert($Condition,[string]$Message) {
    if(!$Condition) { throw "FAIL: $Message" }; $script:checks++
}
function Assert-Throws([scriptblock]$Action,[string]$Message) {
    $threw=$false; try { & $Action | Out-Null } catch { $threw=$true }
    Assert $threw $Message
}
foreach($file in @(Get-ChildItem $repo -Recurse -File | Where-Object Extension -In '.ps1','.psm1')) {
    $tokens=$null; $errors=$null
    $null=[Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors)
    Assert (@($errors).Count -eq 0) ('Parse: '+$file.Name)
}
Import-Module (Join-Path $repo 'src\AsusRyujin.psm1') -Force
$module=Get-Module AsusRyujin
$packet=New-RyujinDutyReport 75 0
Assert ($packet -is [byte[]] -and $packet.Length -eq 65) 'Exact report length/type'
Assert ([BitConverter]::ToString($packet,0,4) -eq 'EC-2A-4B-00') 'Report prefix and percent encoding'
Assert (@($packet[4..64] | Where-Object {$_ -ne 0}).Count -eq 0) 'Payload padding is zero'
Assert-Throws { New-RyujinDutyReport -1 0 } 'Negative duty rejected'
Assert-Throws { New-RyujinDutyReport 101 0 } 'Duty above100 rejected'
Assert ((Get-RyujinFanDemand -CpuTemperature 30 -GpuTemperature 30) -eq 60) 'Idle minimum'
Assert ((Get-RyujinFanDemand -CpuTemperature 80 -GpuTemperature 30) -eq 100) 'CPU can demand full speed'
Assert ((Get-RyujinFanDemand -CpuTemperature 30 -GpuTemperature 78) -eq 100) 'GPU can demand full speed'
Assert ((Get-RyujinFanDemand -CpuTemperature 70 -GpuTemperature 55) -eq 75) 'CPU interpolation point'
Assert ((Get-RyujinFanDemand -CpuTemperature $null -GpuTemperature 40) -eq 100) 'Missing CPU fails high'
Assert ((Get-RyujinFanDemand -CpuTemperature 40 -GpuTemperature $null) -eq 100) 'Missing GPU fails high'
Assert ((Get-RyujinFanDemand -CpuTemperature 40 -CpuOnly) -eq 60) 'Explicit CPU-only mode'
Assert-Throws { Get-RyujinCurveDuty 50 @('60,60','30,75') } 'Descending curve rejected'
Assert-Throws { Get-RyujinCurveDuty 50 @('30,60','30,75') } 'Duplicate temperatures rejected'
Assert-Throws { Get-RyujinCurveDuty ([double]::NaN) @('30,60','60,75') } 'NaN rejected'
foreach($temperature in @(-20,30,60,65,70,80,150)) {
    $duty=Get-RyujinCurveDuty $temperature @('30,60','60,60','70,70','80,75','95,75')
    Assert ($duty -ge 60 -and $duty -le 75) 'Pump curve respects its bounds'
}

# Replace only the private device-opening function in this test process.
$reply=New-Object byte[] 65; $reply[0]=0xec; $reply[1]=2
[Text.Encoding]::ASCII.GetBytes('AURJ0-S452-0205').CopyTo($reply,2)
$fake=[pscustomobject]@{Reply=$reply;Written=@();Disposed=$false;OpenCount=0}
$fake | Add-Member ScriptMethod Write {param($bytes) $this.Written+=,([byte[]]$bytes.Clone())}
$fake | Add-Member ScriptMethod Read {param($destination,$offset,$length) [Array]::Copy($this.Reply,0,$destination,$offset,65); return 65}
$fake | Add-Member ScriptMethod Dispose {$this.Disposed=$true}
& $module {
    param($device)
    $script:FakeStream=$device
    function script:Open-RyujinStream {param($HidSharpPath) $script:FakeStream.OpenCount++; return $script:FakeStream}
} $fake
$r=Set-RyujinFanDuty -HidSharpPath 'not-loaded.dll' -EmbeddedChannel 1 -OtherFanPercent 75 -ChannelMappingConfirmed
Assert $r.WriteCompleted 'Confirmed write completes against fake transport'
Assert ($fake.Written.Count -eq 2) 'Identity query precedes duty write'
Assert ([BitConverter]::ToString($fake.Written[0],0,3) -eq 'EC-82-5C') 'Known identity query'
Assert ([BitConverter]::ToString($fake.Written[1],0,4) -eq 'EC-2A-4B-00') 'Embedded channel1 receives0'
Assert $fake.Disposed 'Stream disposed after success'
$null=Set-RyujinFanDuty -HidSharpPath 'not-loaded.dll' -EmbeddedChannel 0 -OtherFanPercent 60 -ChannelMappingConfirmed
Assert ([BitConverter]::ToString($fake.Written[-1],0,4) -eq 'EC-2A-00-3C') 'Explicit swapped mapping'
$opened=$fake.OpenCount
$null=Set-RyujinFanDuty -HidSharpPath 'not-loaded.dll' -EmbeddedChannel 1 -OtherFanPercent 60 -ChannelMappingConfirmed -WhatIf
Assert ($fake.OpenCount -eq $opened) 'WhatIf performs no HID access'
Assert-Throws { Set-RyujinFanDuty -HidSharpPath 'not-loaded.dll' -EmbeddedChannel 1 -OtherFanPercent 75 } 'Unconfirmed mapping cannot write'
$before=$fake.Written.Count
$fake.Reply[16]=[byte][char]'6'; $fake.Disposed=$false
Assert-Throws { Set-RyujinFanDuty -HidSharpPath 'not-loaded.dll' -EmbeddedChannel 1 -OtherFanPercent 75 -ChannelMappingConfirmed } 'Unobserved firmware rejected'
Assert ($fake.Written.Count -eq $before+1) 'Firmware mismatch sends query but no duty'
Assert $fake.Disposed 'Stream disposed after identity failure'

# Apply profile changes only to a synthetic temporary fixture, never to the installed profile.
$work=Join-Path ([IO.Path]::GetTempPath()) ('ryujin-tests-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
$profilePath=Join-Path $work 'profile.json'
$fixture=[ordered]@{__VERSION__='288';FanControl=@{
    Controls=@(foreach($id in @('pump','case','untouched')) {
        [ordered]@{Identifier=$id;Enable=$false;ManualControl=$true;ForceApply=$false;SelectedFanCurve=$null;MinimumPercent=100;MaximumPercent=100;ManualControlValue=100;SelectedStart=100;SelectedStop=0;SelectedOffset=0;SelectedCommandStepUp=100;SelectedCommandStepDown=100}
    });FanCurves=@();TemperatureSensors=@(@{Identifier='cpu-temp'},@{Identifier='gpu-temp'})
}}
$fixture | ConvertTo-Json -Depth 12 | Set-Content $profilePath -Encoding UTF8
$params=@{ProfilePath=$profilePath;PumpControlIdentifier='pump';OtherControlIdentifiers=@('case');CpuTemperatureIdentifier='cpu-temp';GpuTemperatureIdentifier='gpu-temp';BackupDirectory=(Join-Path $work 'backups')}
$oldHash=(Get-FileHash $profilePath).Hash
& (Join-Path $repo 'scripts\Set-FanControlProfile.ps1') @params -WhatIf
Assert ((Get-FileHash $profilePath).Hash -eq $oldHash) 'Profile WhatIf leaves file unchanged'
$null=& (Join-Path $repo 'scripts\Set-FanControlProfile.ps1') @params
$saved=Get-Content $profilePath -Raw | ConvertFrom-Json
$pump=@($saved.FanControl.Controls | Where-Object Identifier -EQ 'pump')[0]
$case=@($saved.FanControl.Controls | Where-Object Identifier -EQ 'case')[0]
$other=@($saved.FanControl.Controls | Where-Object Identifier -EQ 'untouched')[0]
Assert (!$pump.ManualControl -and $pump.MaximumPercent -eq 75 -and $pump.MinimumPercent -eq 60) 'Pump automatic capped75'
Assert (!$case.ManualControl -and $case.MaximumPercent -eq 100) 'Selected case automatic'
Assert ($other.ManualControl -and !$other.Enable -and $other.MinimumPercent -eq 100) 'Unselected header preserved'
Assert (@(Get-ChildItem (Join-Path $work 'backups') -Recurse -Filter profile.json).Count -eq 1) 'Backup created'
$before=(Get-FileHash $profilePath).Hash
$overlap=$params.Clone(); $overlap.OtherControlIdentifiers=@('pump')
Assert-Throws { & (Join-Path $repo 'scripts\Set-FanControlProfile.ps1') @overlap } 'Pump/ordinary overlap rejected'
Assert ((Get-FileHash $profilePath).Hash -eq $before) 'Rejected update preserves profile'
Write-Output "PASS: $checks checks; no hardware access or real profile/task changes."
Write-Output "Temporary profile fixture retained at: $work"
exit 0
