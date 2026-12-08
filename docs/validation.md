# Validation and publication scope

## Extraction

The public code was adapted from a working local investigation into first-generation ASUS RYUJIN USB fan control. Machine names, private drive paths, network addresses, account information, device paths, serial numbers, actual Fan Control profiles, runtime logs, task XML, raw REA bundles and vendor binaries are excluded. This repository starts with new history containing only the selected original source/documentation.

The public version replaces fixed machine paths with explicit dependency/config/profile parameters, defaults the worker to preview, requires human channel-mapping confirmation for duty writes, and requires explicitly identified motherboard headers for profile integration. The original installation and scheduled task are not modified by this extraction.

## Tested

- PowerShell syntax for all committed scripts/module.
- 65-byte packet type/length/padding and decimal percent encoding.
- Known firmware query, rejection of unsupported identity before duty write, and stream disposal using a fake transport.
- Embedded output fixed0 for both explicit channel mappings; unconfirmed mappings rejected.
- `-WhatIf` performs no HID access or profile changes.
- CPU/GPU maximum demand, interpolation, missing required sensor fallback and curve validation.
- Pump60–75curve bounds, synthetic V288 selected-header changes, unselected-header preservation and Robocopy backup.

Tests create only temporary fixture files. They do not load HIDSharp, open a real cooler, alter a real Fan Control profile, register tasks, or need an administrator token.

## Original hardware observations

The original setup returned `AURJ0-S452-0205` to the known query and accepted USB writes at the transport level. A person identified the embedded output during isolated tests. Its separate existing worker read CPU/GPU temperatures and repeatedly transmitted the intended duty bytes. It used the Microsoft inbox HID device driver. Separate motherboard control relied on Fan Control/PawnIO; that is not an ASUS USB driver requirement.

## Not established

- Mechanical speed, physical stop, duty readback or RPM acknowledgment from these commands.
- A verified first-generation pump-specific USB command or universal physical channel/header mapping.
- Compatibility with other firmware, RYUJIN generations, ASUS boards, USB interfaces, GPUs or PowerShell/HIDSharp runtime combinations.
- End-to-end operation of the refactored public background worker or task on arbitrary hardware.
- Actual reboot/logon persistence, enforcement while logged out, or behavior across power loss.
- Instantaneous enforcement if another program writes the same hardware, the worker exits, or USB is unavailable.

The75% limit is applied by the optional Fan Control profile helper to a caller-identified pump header. A JSON value or “write completed” status is not independent proof that a pump obeys that limit. Check the dashboard and hardware before relying on automatic operation.
