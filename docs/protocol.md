# First-generation RYUJIN S452 protocol notes

These are independently written observations from static analysis of official ASUS packages and a narrowly scoped live experiment. This document is not an ASUS protocol specification. No disassembly, decompiled proprietary source, firmware image, or ASUS executable is distributed here.

## Identity and admission

| Property | Observed value |
| --- | --- |
| USB VID:PID | `0B05:18AE` |
| Product descriptor | `ROG_RYUJIN` |
| Input/output report size | 65bytes, including report ID |
| Firmware ASCII identity | `AURJ0-S452-0205` |
| Firmware INI usage/page | `00A1` / `FF72` |

The implementation admits exactly one matching device, verifies product/report lengths, then verifies firmware before any duty write. It does not select a device by serial number or publish USB paths. Unique-device selection is by VID/PID and descriptors; usage/page are recorded for reference rather than separately parsed by this implementation. Multi-interface/multi-device configurations are not supported.

## Firmware query

65-byte request: `EC 82 5C` followed by62zero bytes.

Observed response: `EC 02`, followed by ASCII `AURJ0-S452-0205` and zero padding. Response bytes2–16 contain the15-character identity. The implementation rejects any other identity. The version is not a write-command acknowledgment.

## Duty write

| Offset | Meaning |
| --- | --- |
| 0 | `EC`, report ID |
| 1 | `2A`, S452 fan-duty command |
| 2 | First indexed fanList duty, decimal percentage |
| 3 | Second indexed fanList duty, decimal percentage |
| 4–64 | Zeros in the observed setter |

Examples: `EC 2A 64 00 ...` commands channel0=100%, channel1=0%; `EC 2A 4B 00 ...` commands75%/0%. Duty bytes are0–100, not0–255.

One person observing isolated output changes identified zero-basedchannel1 as the embedded60mm fan on the tested installation. This is a local physical observation, not a USB descriptor guarantee. The second output is otherwise called “other USB fan” because its exact physical wiring has not been established. **Do not relabel either USB byte as a verified pump command.** The public setter requires an explicit embedded-channel selection and mapping confirmation.

The recovered ASUS setter writes65bytes without reading a duty acknowledgment. This project therefore reports transport completion only. RPM telemetry, duty readback, liquid-temperature offsets, settings persistence, firmware-default restoration and pump-specific USB control were not established. Later-generation RYUJIN opcodes must not be transplanted into this first-generation device.

## Static corroboration

ASUS AacAIOFan HAL1.2.0.0 x64 artifact SHA256:
`0D2D44873DBD1E83C054074E2A542AEFFE4B72B6CCB85796974BCF530C90190A`.

The inspected DLL had a valid ASUS signature. Its PID18AE branch names ROG RYUJIN and constructs the S452 path. Observed native locations in that exact build:

| Location | Observation |
| --- | --- |
| `0x180057480` | FANPlayer initialization separates fanList and pumpList |
| `0x180057AB0` | Sequential percentage calculation |
| `0x180057D70` | S452 type3 branch forwards first two fanList duty bytes to command2A |
| `0x18010C160` | S452 vtable; offsetB8 points to writeCommand |
| `0x18002E820` | writeCommand creates `[EC,command,63payloadbytes]` |
| `0x180046480` | HID transport writes65bytes |

The type5 pumpList and255-scaling path belongs to different hardware handling and was not used for this implementation. Addresses are build-specific and are included as reproducibility pointers, not callable APIs.

LiveDash1.05.06 provided independent framing and firmware-query corroboration. Its AuraIC.dll SHA256 is `4300AEA485DC558908F05EEEF616A0E508AE1820BE0DD3E6AEAD9AE552669D1B`; it differs from the similarly named DLL in the firmware updater. Do not mix addresses or assumptions between builds.

## Primary material

- [ASUS RYUJIN360 product/support](https://rog.asus.com/cooling/cpu-liquid-coolers/rog-ryujin/rog-ryujin-360-model/helpdesk_download/)
- [Official ASUS LiveDash1.05.06 archive](https://dlcdnets.asus.com/pub/ASUS/mb/14Utilities/LiveDash_1.05.06.zip)
- [Official ASUS AIOFan HAL archive inspected](https://dlcdn-rogboxbu2.asus.com/pub/ASUS/APService/Gaming/SYS/ROGS/15266-RI71OR-029100f4ebf847ede2f761863feb3e84.zip), ZIP SHA256 `B052F1F62AE7A815D1F12FBA148C3183BFB992B0183BF86FC65DDEEA17941CF0`
- [Official ASUS first-generation firmware updater archive](https://dlcdnets.asus.com/pub/ASUS/mb/accessory/ROG_RYUJIN_240/RYUJIN_V1.01.02_build0114.zip). This240-named directory was also linked by the360support catalogue; no firmware updater was executed.
- [Microsoft HIDP_CAPS field layout](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/hidpi/ns-hidpi-_hidp_caps)

Archives are linked for provenance only. The scripts do not acquire or execute them. This repository's license covers its original code/documentation, not the linked ASUS packages.
