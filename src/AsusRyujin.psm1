# Original PowerShell implementation of the observed first-generation S452 HID protocol.
Set-StrictMode -Version Latest

function New-RyujinDutyReport {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][ValidateRange(0,100)][int]$Channel0Percent,
        [Parameter(Mandatory=$true)][ValidateRange(0,100)][int]$Channel1Percent
    )
    $packet = New-Object byte[] 65
    $packet[0] = 0xec; $packet[1] = 0x2a
    $packet[2] = [byte]$Channel0Percent; $packet[3] = [byte]$Channel1Percent
    return ,$packet
}

function Get-RyujinCurveDuty {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][double]$Temperature,
          [Parameter(Mandatory=$true)][string[]]$Points)
    if([double]::IsNaN($Temperature) -or [double]::IsInfinity($Temperature)) { throw 'Temperature must be finite.' }
    if($Points.Count -lt 2) { throw 'A curve needs at least two points.' }
    $pairs = @($Points | ForEach-Object {
        $parts = $_.Split(',')
        if($parts.Count -ne 2) { throw 'Curve points must be temperature,percent.' }
        ,@([double]::Parse($parts[0],[Globalization.CultureInfo]::InvariantCulture),
           [double]::Parse($parts[1],[Globalization.CultureInfo]::InvariantCulture))
    })
    for($i=0; $i -lt $pairs.Count; $i++) {
        foreach($value in $pairs[$i]) {
            if([double]::IsNaN($value) -or [double]::IsInfinity($value)) { throw 'Curve values must be finite.' }
        }
        if($pairs[$i][1] -lt 0 -or $pairs[$i][1] -gt 100) { throw 'Curve duty is outside 0..100.' }
        if($i -gt 0 -and $pairs[$i][0] -le $pairs[$i-1][0]) { throw 'Curve temperatures must increase strictly.' }
    }
    if($Temperature -le $pairs[0][0]) { return $pairs[0][1] }
    for($i=1; $i -lt $pairs.Count; $i++) {
        if($Temperature -le $pairs[$i][0]) {
            $a=$pairs[$i-1]; $b=$pairs[$i]
            return $a[1]+($Temperature-$a[0])*($b[1]-$a[1])/($b[0]-$a[0])
        }
    }
    return $pairs[-1][1]
}

function Get-RyujinFanDemand {
    [CmdletBinding()]
    param([Nullable[double]]$CpuTemperature,[Nullable[double]]$GpuTemperature,
          [switch]$CpuOnly)
    $validCpu = $null -ne $CpuTemperature -and $CpuTemperature -ge 1 -and $CpuTemperature -le 115
    $validGpu = $null -ne $GpuTemperature -and $GpuTemperature -ge 1 -and $GpuTemperature -le 115
    if(!$validCpu -or (!$CpuOnly -and !$validGpu)) { return 100 }
    $cpu=Get-RyujinCurveDuty $CpuTemperature @('30,60','60,60','70,75','80,100','95,100')
    $gpu=60
    if(!$CpuOnly) { $gpu=Get-RyujinCurveDuty $GpuTemperature @('30,60','55,60','65,75','78,100','95,100') }
    return [int][Math]::Ceiling([Math]::Max(60,[Math]::Min(100,[Math]::Max($cpu,$gpu))))
}

function Open-RyujinStream {
    param([Parameter(Mandatory=$true)][string]$HidSharpPath)
    if($env:OS -ne 'Windows_NT') { throw 'Live HID access is supported on Windows only.' }
    if(!(Test-Path -LiteralPath $HidSharpPath -PathType Leaf)) { throw 'Supply an existing trusted HidSharp.dll.' }
    [Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $HidSharpPath).Path) | Out-Null
    $devices=@([HidSharp.DeviceList]::Local.GetHidDevices(0x0b05,0x18ae))
    if($devices.Count -ne 1) { throw 'Expected exactly one first-generation RYUJIN (0B05:18AE).' }
    $device=$devices[0]
    if($device.GetProductName() -ne 'ROG_RYUJIN' -or $device.GetMaxInputReportLength() -ne 65 -or $device.GetMaxOutputReportLength() -ne 65) {
        throw 'Unexpected product name or HID report size.'
    }
    $stream=$device.Open(); $stream.ReadTimeout=2000; $stream.WriteTimeout=2000
    return $stream
}

function Read-RyujinIdentity {
    param([Parameter(Mandatory=$true)]$Stream)
    $request=New-Object byte[] 65
    $request[0]=0xec; $request[1]=0x82; $request[2]=0x5c
    $Stream.Write($request)
    $response=New-Object byte[] 65
    $length=$Stream.Read($response,0,65)
    if($length -ne 65 -or $response[0] -ne 0xec -or $response[1] -ne 2) { throw 'Unexpected firmware identity response.' }
    $identity=[Text.Encoding]::ASCII.GetString($response,2,15)
    if($identity -ne 'AURJ0-S452-0205') { throw 'Only the observed AURJ0-S452-0205 firmware is admitted.' }
    return $identity
}

function Get-RyujinFirmware {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$HidSharpPath)
    $stream=$null
    try {
        $stream=Open-RyujinStream $HidSharpPath
        [pscustomobject]@{Product='ROG_RYUJIN';UsbId='0B05:18AE';Firmware=(Read-RyujinIdentity $stream);SettingsChanged=$false}
    } finally { if($stream) { $stream.Dispose() } }
}

function Set-RyujinFanDuty {
    [CmdletBinding(SupportsShouldProcess=$true)]
    param(
        [Parameter(Mandatory=$true)][string]$HidSharpPath,
        [Parameter(Mandatory=$true)][ValidateSet(0,1)][int]$EmbeddedChannel,
        [Parameter(Mandatory=$true)][ValidateRange(60,100)][int]$OtherFanPercent,
        [switch]$ChannelMappingConfirmed
    )
    if(!$ChannelMappingConfirmed) { throw 'Confirm the physical embedded-fan channel before applying any duty.' }
    # This tool's embedded-fan-off policy always sends zero to the confirmed embedded output.
    $channel0=$OtherFanPercent; $channel1=0
    if($EmbeddedChannel -eq 0) { $channel0=0; $channel1=$OtherFanPercent }
    $packet=New-RyujinDutyReport $channel0 $channel1
    $result=[ordered]@{EmbeddedChannel=$EmbeddedChannel;EmbeddedFanPercent=0;OtherFanPercent=$OtherFanPercent;WriteCompleted=$false;DutyReadbackAvailable=$false;RpmVerified=$false}
    if($PSCmdlet.ShouldProcess('ROG_RYUJIN 0B05:18AE','Set confirmed embedded fan0%, other USB fan duty')) {
        $stream=$null
        try {
            $stream=Open-RyujinStream $HidSharpPath
            $result.Firmware=Read-RyujinIdentity $stream
            $stream.Write($packet); $result.WriteCompleted=$true
        } finally { if($stream) { $stream.Dispose() } }
    }
    [pscustomobject]$result
}

function Get-AsusCpuTemperature {
    [CmdletBinding()]
    param()
    $hw=Get-CimInstance -Namespace root\wmi -ClassName ASUSHW -ErrorAction Stop
    $count=[int](Invoke-CimMethod -InputObject $hw -MethodName sensor_get_number -ErrorAction Stop).Data
    if($count -lt 1 -or $count -gt 128) { throw 'Unexpected ASUS sensor count.' }
    $matches=@(for($i=0;$i -lt $count;$i++) {
        $info=Invoke-CimMethod -InputObject $hw -MethodName sensor_get_info -Arguments @{Index=[byte]$i} -ErrorAction Stop
        if($info.Name -eq 'CPU Temperature') { [pscustomobject]@{Index=[byte]$i;Source=[byte]$info.Source} }
    })
    if($matches.Count -ne 1) { throw 'CPU Temperature sensor was not found uniquely.' }
    $null=Invoke-CimMethod -InputObject $hw -MethodName sensor_update_buffer -Arguments @{Source=$matches[0].Source} -ErrorAction Stop
    $value=[double](Invoke-CimMethod -InputObject $hw -MethodName sensor_get_value -Arguments @{Index=$matches[0].Index} -ErrorAction Stop).Data
    if($value -lt 1 -or $value -gt 115) { throw 'Invalid CPU temperature.' }
    return $value
}

function Get-NvidiaGpuTemperature {
    [CmdletBinding()]
    param([string]$NvidiaSmiPath="$env:WINDIR\System32\nvidia-smi.exe")
    $process=$null
    try {
        $info=New-Object Diagnostics.ProcessStartInfo
        $info.FileName=$NvidiaSmiPath; $info.Arguments='--query-gpu=temperature.gpu --format=csv,noheader,nounits'
        $info.UseShellExecute=$false; $info.CreateNoWindow=$true; $info.RedirectStandardOutput=$true; $info.RedirectStandardError=$true
        $process=New-Object Diagnostics.Process; $process.StartInfo=$info; $null=$process.Start()
        if(!$process.WaitForExit(3000)) { $process.Kill(); throw 'nvidia-smi timed out.' }
        if($process.ExitCode -ne 0) { throw 'nvidia-smi failed.' }
        $values=@($process.StandardOutput.ReadToEnd().Trim() -split '\r?\n' | ForEach-Object { [double]::Parse($_,[Globalization.CultureInfo]::InvariantCulture) })
        $value=($values | Measure-Object -Maximum).Maximum
        if($null -eq $value -or $value -lt 1 -or $value -gt 115) { throw 'Invalid GPU temperature.' }
        return [double]$value
    } finally { if($process) { $process.Dispose() } }
}

Export-ModuleMember -Function New-RyujinDutyReport,Get-RyujinCurveDuty,Get-RyujinFanDemand,Get-RyujinFirmware,Set-RyujinFanDuty,Get-AsusCpuTemperature,Get-NvidiaGpuTemperature
