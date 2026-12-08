# Preview by default; -Apply enables USB duty writes. Does not change pump headers.
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ConfigPath,
    [switch]$Apply,
    [switch]$Loop,
    [string]$StatePath=(Join-Path $env:LOCALAPPDATA 'AsusRyujinFanControl\status.json')
)
$ErrorActionPreference='Stop'
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'src\AsusRyujin.psm1') -Force
$config=Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if($config.EmbeddedChannel -notin @(0,1)) { throw 'EmbeddedChannel must explicitly be0 or1.' }
if($Apply -and $config.ChannelMappingConfirmed -ne $true) { throw 'Confirm your physical channel mapping in the local configuration first.' }
$mutex=New-Object Threading.Mutex($false,'Local\AsusRyujinFanControl-PublicPolicy')
if(!$mutex.WaitOne(0)) { $mutex.Dispose(); throw 'This policy worker is already running.' }
$current=100; $lowerSince=$null
try {
    do {
        $cpu=$null; $gpu=$null; $failures=@()
        try { $cpu=Get-AsusCpuTemperature } catch { $failures+='CPU: '+$_.Exception.Message }
        if($config.UseGpu) {
            try { $gpu=Get-NvidiaGpuTemperature } catch { $failures+='GPU: '+$_.Exception.Message }
        }
        $target=Get-RyujinFanDemand -CpuTemperature $cpu -GpuTemperature $gpu -CpuOnly:(!$config.UseGpu)
        if($target -ge $current) { $current=$target; $lowerSince=$null }
        elseif($null -eq $lowerSince) { $lowerSince=[DateTime]::UtcNow }
        elseif(([DateTime]::UtcNow-$lowerSince).TotalSeconds -ge 15) { $current=[Math]::Max($target,$current-2) }
        $written=$false
        if($Apply) {
            try {
                $result=Set-RyujinFanDuty -HidSharpPath $config.HidSharpPath -EmbeddedChannel $config.EmbeddedChannel -OtherFanPercent $current -ChannelMappingConfirmed
                $written=$result.WriteCompleted
            } catch { $failures+='USB: '+$_.Exception.Message }
        }
        $status=[ordered]@{Utc=[DateTime]::UtcNow.ToString('o');Preview=(!$Apply);CpuTemperature=$cpu;GpuTemperature=$gpu;EmbeddedFanPercent=0;OtherFanTargetPercent=$target;OtherFanCommandPercent=$current;WriteCompleted=$written;RpmVerified=$false;Errors=$failures}
        $parent=Split-Path -Parent ([IO.Path]::GetFullPath($StatePath))
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
        $temp=Join-Path $parent ('status-'+[guid]::NewGuid().ToString('N')+'.tmp')
        $status | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $temp -Encoding UTF8
        Move-Item -LiteralPath $temp -Destination $StatePath -Force
        if(!$Loop) { [pscustomobject]$status }
        if($Loop) { Start-Sleep -Seconds 5 }
    } while($Loop)
} finally { $mutex.ReleaseMutex(); $mutex.Dispose() }
