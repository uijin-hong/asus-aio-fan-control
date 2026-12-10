# ASUS RYUJIN Controller

Windows PowerShell tools for the **first-generation ASUS ROG RYUJIN**, USB **`0B05:18AE`**, observed firmware **`AURJ0-S452-0205`**.

ASUS 1세대 RYUJIN의 USB 팬 제어 코드를 별도 프로젝트로 정리했습니다. 내장 60mm 팬을 끄고, 나머지 팬을 CPU/GPU 온도에 맞춰 제어하며, Fan Control을 통해 확인된 펌프 헤더에 최대 75% 제한을 설정할 수 있습니다.

**Experimental, narrowly scoped hardware support.** This is an independent project, not an ASUS product. RYUJIN II/III/IV are not supported. USB identity alone does not distinguish the 240 and 360 variants. No ASUS executables, firmware, drivers, decompiled source, or runtime logs are distributed.

## Policy and ownership

| Component | Policy | Owner |
| --- | --- | --- |
| Confirmed embedded 60mm fan | Always command 0% | USB worker |
| Separately identified motherboard pump header | CPU temperature curve, 60–75%, maximum 75% | Fan Control V288 |
| Selected motherboard case/radiator headers | Maximum CPU/GPU demand, 60–100% | Fan Control V288 |
| Other USB fan output | Maximum CPU/GPU demand, 60–100% | USB worker |

On the original tested installation, the second USB duty byte (zero-based channel 1) was identified as the embedded fan by a person observing isolated tests. **That mapping is not assumed to be universal.** The example configuration starts with `ChannelMappingConfirmed: false`; confirm the output on your own hardware before allowing a write. This project deliberately does not automate stopping unidentified outputs.

The USB fan setter is **not a verified pump-speed API**. The pump header and its actual RPM need independent identification. A successful HID write or saved profile does not prove mechanical speed or physical stop.

## Requirements

- Windows; Windows PowerShell 5.1 is the locally tested runtime.
- The exact USB product and firmware above. Other identities are rejected before duty writes.
- A trusted, separately obtained [HIDSharp](https://software.seekye.com/hidsharp) `HidSharp.dll` compatible with your PowerShell runtime. An existing [Fan Control](https://github.com/Rem0o/FanControl.Releases) installation may already include it. This repository does not download or bundle dependencies.
- ASUS `root\wmi:ASUSHW` exposing a sensor named `CPU Temperature` for automatic mode. Administrator access may be required. Compatibility of this interface was observed on a CROSSHAIR VI EXTREME; other motherboards are not established.
- NVIDIA `nvidia-smi.exe` for the default GPU temperature input. Set `UseGpu` to `false` only if you intentionally want CPU-only control. Other GPU vendors are not implemented.
- Fan Control **V288** for the optional motherboard-profile helper. This helper rejects other profile schema versions. The USB functions do not require Fan Control itself.

Avoid running another program that writes the same USB outputs. Do not run this public worker alongside a pre-existing custom RYUJIN worker. The worker's duplicate-instance mutex covers this project's worker, not unrelated applications.

## Firmware query and one-time command

Run PowerShell with a process-scoped execution policy appropriate to your environment. No script changes the persistent Windows execution policy.

```powershell
Import-Module .\src\AsusRyujin.psm1
$hid = 'C:\Path\To\HidSharp.dll'
Get-RyujinFirmware -HidSharpPath $hid

# Preview: does not open HID or transmit anything.
Set-RyujinFanDuty -HidSharpPath $hid -EmbeddedChannel 1 `
  -OtherFanPercent 75 -ChannelMappingConfirmed -WhatIf

# Apply only after physically confirming channel 1 is the embedded fan.
# Commands the other USB fan to75%, embedded output to0%.
Set-RyujinFanDuty -HidSharpPath $hid -EmbeddedChannel 1 `
  -OtherFanPercent 75 -ChannelMappingConfirmed
```

`Get-RyujinFirmware` transmits a known identity request; it is not passive observation. Live reads/writes have 2-second transport timeouts. The firmware guard admits only the observed identity. `Set-RyujinFanDuty` accepts `OtherFanPercent` 60–100 and requires explicit mapping confirmation. `-WhatIf` previews without loading HIDSharp.

## Temperature worker

Create **`policy.local.json`**, which is ignored by Git, using `examples/policy.example.json` as the template. Enter the dependency path and verified channel mapping. Keep the example's confirmation flag false until mapping is established.

```powershell
# Preview one temperature calculation; no USB query or duty writes.
.\scripts\Invoke-FanPolicy.ps1 -ConfigPath .\policy.local.json

# Apply once, or continuously every5seconds.
.\scripts\Invoke-FanPolicy.ps1 -ConfigPath .\policy.local.json -Apply
.\scripts\Invoke-FanPolicy.ps1 -ConfigPath .\policy.local.json -Apply -Loop
```

The worker always commands the confirmed embedded fan to0%. The other USB output uses the greater CPU/GPU demand. CPU points: 60°C→60%, 70°C→75%, 80°C→100%. GPU points: 55°C→60%, 65°C→75%, 78°C→100%; intermediate values interpolate. Missing or invalid required temperatures command the other output100%. Temperature failure does not change the embedded0% policy. USB disconnection prevents enforcement until a connection succeeds again.

Increases are immediate; reductions wait15seconds then fall2percentage points per iteration. Startup begins at100% for the other output and gradually approaches its demand. Only the latest JSON status is retained at `%LOCALAPPDATA%\AsusRyujinFanControl\status.json`; override with `-StatePath`. `WriteCompleted` means transport completion, not duty/RPM readback. The worker does not set pump-header duty or launch Fan Control.

## Optional Fan Control profile integration

First identify your pump header, the other fan headers, and valid temperature IDs in Fan Control. Header numbering is motherboard-specific. The helper requires those identifiers explicitly and rejects a pump ID duplicated in the ordinary-fan list.

```powershell
# Replace every placeholder with an identifier from your own V288 profile.
$settings = @{
  ProfilePath = 'C:\Path\To\profile.json'
  PumpControlIdentifier = '<verified-pump-control-id>'
  OtherControlIdentifiers = @('<verified-case-control-id>')
  CpuTemperatureIdentifier = '<cpu-temperature-id>'
  GpuTemperatureIdentifier = '<gpu-temperature-id>'
}
.\scripts\Set-FanControlProfile.ps1 @settings -WhatIf
.\scripts\Set-FanControlProfile.ps1 @settings
```

The helper uses Robocopy to back up the profile, creates dedicated curves, and modifies only the selected controls. Pump curve: ≤60°C→60%, 70°C→70%, ≥80°C→75%, plus a separate control maximum75%. Other selected headers use CPU/GPU maximum demand, 60–100%. Unselected controls are preserved. Existing curve names outside this project's prefix are preserved.

Close Fan Control before editing, then reopen the saved profile; alternatively pass `-FanControlExecutable 'C:\Path\To\FanControl.exe'` to request a normal profile reload. Backups default to `%LOCALAPPDATA%\AsusRyujinFanControl\backups`; override with `-BackupDirectory`. Saved-profile changes do not establish that the running app accepted them: verify its dashboard and actual temperatures/RPM. Configure Fan Control's own startup separately if needed.

## Optional login task

After confirming the local policy and successful foreground operation, run an **administrator PowerShell**:

```powershell
.\scripts\Install-LogonTask.ps1 -ConfigPath .\policy.local.json -WhatIf
.\scripts\Install-LogonTask.ps1 -ConfigPath .\policy.local.json -StartNow
```

The installer copies only this project's module/worker with Robocopy and serializes your local config under `%LOCALAPPDATA%\AsusRyujinFanControl\app`. It registers `ASUS RYUJIN Fan Policy` for the current interactive user's logon with the highest token, hidden PowerShell, duplicate-instance suppression and restart-on-failure. It refuses to replace an existing task. `-TaskName` and `-InstallDirectory` can override defaults. `-StartNow` is optional; otherwise it first runs at the next logon. No kernel driver, ASUS suite, Fan Control startup task, or reboot is installed/triggered.

The task uses local paths so it does not depend on a mapped project drive. Do not place the installation inside this source repository. Check status freshness/errors after installing. Persistence starts at user logon; operation before logon and actual reboot behavior have not been established in this public extraction.

To stop only this project's worker from an administrator shell:

```powershell
Disable-ScheduledTask -TaskName 'ASUS RYUJIN Fan Policy'
Stop-ScheduledTask -TaskName 'ASUS RYUJIN Fan Policy'
```

Stopping leaves the last transmitted USB duties in place; it does not restore firmware automatic mode. To recover a motherboard profile, close Fan Control and restore a chosen backup using Robocopy. No automatic firmware-default/reset command is implemented.

## Tests and evidence

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-Tests.ps1
```

Tests run without hardware or elevation: framing, firmware rejection, mapping confirmation, `-WhatIf` behavior, stream cleanup, CPU/GPU maximum demand, missing-temperature behavior, and V288 profile backup/isolation/cap checks against synthetic temporary files. GitHub Actions runs the same suite on Windows PowerShell and PowerShell7. Temporary profile fixtures are retained under the OS temp directory for inspection.

The original installation demonstrated identity response, duty-packet write completion, human identification of the embedded channel, live temperature reads and repeated USB writes. This generalized public extraction has hardware-free tests; it has **not replaced the original running installation**. Actual RPM/readback, universal channel mapping and reboot persistence remain unverified. See [protocol notes](docs/protocol.md) and [validation scope](docs/validation.md).

## License

Original code and documentation: [MIT](LICENSE). HIDSharp, Fan Control and ASUS software remain under their respective licenses and are not bundled. No affiliation or endorsement is implied.
