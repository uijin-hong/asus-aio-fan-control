# Install only the USB policy worker, not Fan Control or a kernel driver.
[CmdletBinding(SupportsShouldProcess=$true)]
param(
    [Parameter(Mandatory=$true)][string]$ConfigPath,
    [string]$InstallDirectory=(Join-Path $env:LOCALAPPDATA 'AsusRyujinFanControl\app'),
    [string]$TaskName='ASUS RYUJIN Fan Policy',
    [switch]$StartNow
)
$ErrorActionPreference='Stop'
$principal=New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if(!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run in an administrator PowerShell for ASUS WMI access and task registration.' }
$config=Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if($config.ChannelMappingConfirmed -ne $true -or $config.EmbeddedChannel -notin @(0,1)) { throw 'Confirm physical channel mapping in the local config before installing.' }
if(!(Test-Path -LiteralPath $config.HidSharpPath -PathType Leaf)) { throw 'Configured HidSharp.dll is missing.' }
if(Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) { throw 'Task already exists; inspect/remove that exact task before replacing it.' }
$repo=Split-Path -Parent $PSScriptRoot
$install=[IO.Path]::GetFullPath($InstallDirectory).TrimEnd('\')
$source=[IO.Path]::GetFullPath($repo).TrimEnd('\')
if($install -eq $source -or $install.StartsWith($source+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Install outside this source repository to keep local config private.' }
if($PSCmdlet.ShouldProcess($TaskName,'Copy worker/config locally and register highest-token interactive logon task')) {
    foreach($directory in @('src','scripts')) {
        $destination=Join-Path $install $directory
        New-Item -ItemType Directory -Path $destination -Force | Out-Null
        $file=if($directory -eq 'src'){'AsusRyujin.psm1'}else{'Invoke-FanPolicy.ps1'}
        & robocopy (Join-Path $repo $directory) $destination $file /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
        if($LASTEXITCODE -ge 8) { throw 'Worker copy failed.' }
    }
    $policyPath=Join-Path $install 'policy.local.json'
    # Serialize local config; do not copy or publish any runtime logs.
    $config | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $policyPath -Encoding UTF8
    $worker=Join-Path $install 'scripts\Invoke-FanPolicy.ps1'
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent().Name
    $action=New-ScheduledTaskAction -Execute "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "'+$worker+'" -ConfigPath "'+$policyPath+'" -Apply -Loop') -WorkingDirectory $install
    $trigger=New-ScheduledTaskTrigger -AtLogOn -User $identity
    $p=New-ScheduledTaskPrincipal -UserId $identity -LogonType Interactive -RunLevel Highest
    $settings=New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -RestartCount 3 -RestartInterval ([TimeSpan]::FromMinutes(1))
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $p -Settings $settings -Description 'First-generation RYUJIN confirmed embedded fan0%; other USB fan temperature automatic.' | Out-Null
    if($StartNow) { Start-ScheduledTask -TaskName $TaskName }
    [pscustomobject]@{TaskName=$TaskName;InstalledAt=$install;StartRequested=[bool]$StartNow;RebootTested=$false}
}
