# Protocol notes

Status: work in progress. Anything not marked **verified** is from static analysis only and has not yet been confirmed on hardware.

## Transport

The printers are BLE peripherals. Several GATT layouts exist across models. A client should discover services and pick the first layout that matches.

| Service | Write | Notify | Notes |
|---|---|---|---|
| `0000ae30-…` | `ae01` (commands), `ae03` (bulk image data) | `ae02` | Most common layout |
| `0000ff00-…` | `ff02` | `ff01`, `ff03` | |
| `0000200a-…` | `202a` | `203a`, `204a` | |
| `0000ae00-…` | `ae01` | `ae04` | |
| `0000ab00-…` | `ab01` | `ab03` | |
| `0000ae80-…` | `ae81` | | |
| `49535343-fe7d-4ae5-8fa9-9fafd205e455` | `49535343-8841-43f4-a8d4-ecbe34729bb3` | | ISSC/Microchip transparent UART |

All short UUIDs use the Bluetooth base `0000xxxx-0000-1000-8000-00805f9b34fb`.

Some models also expose classic Bluetooth SPP (`00001101-…`).

### Advertising

| Advertised name | Advertised service | Verified |
|---|---|---|
| `MXW01` | `0000af30-…` | **verified** (scan) |

## Frame format

Every command is one frame:

```
51 78 | cmd | type | len_lo len_hi | data[len] | crc8 | FF
```

| Field | Size | Notes |
|---|---|---|
| magic | 2 | `51 78` |
| cmd | 1 | Command code |
| type | 1 | `00` for host-to-printer commands; `01` seen on some `Dx` commands |
| len | 2 | Little-endian length of `data` |
| data | len | Payload |
| crc8 | 1 | CRC-8, polynomial `0x07`, init `0x00`, over `data` only |
| end | 1 | `FF` |

The CRC is **verified** against known-good frames. Examples:

```
51 78 A1 00 02 00 30 00 F9 FF
51 78 A1 00 02 00 01 00 15 FF
51 78 A6 00 01 00 05 1B FF
```

## `22 21` dialect (MXW01, V5X family)

Some models, including the **MXW01**, use the same frame layout with a different magic:

```
22 21 | cmd | type | len_lo len_hi | data[len] | crc8 | FF
```

Same CRC-8 (poly `0x07`) over `data`.

| Cmd | Direction | Data | Meaning |
|---|---|---|---|
| `A1` | host to printer | `00` | Request status. Reply `A1` carries the status code, battery and temperature |
| `A2` | host to printer | 1 byte | Set print density (heat level) |
| `A9` | host to printer | `lines_lo lines_hi 30 mode` | Start print job of `lines` rows. `mode` `00` = 1-bit, `02` = grayscale |
| `A9` | printer to host | ... `status` | `status` `00` = ready, start sending image data |
| (raw) | host to printer | image rows | Sent to the data characteristic, not framed. 384 dots = 48 bytes per row |
| `AD` | host to printer | `00` | End of image data, print |
| `AE` | printer to host | `10 70` / `00 00` | Flow control: buffer full (pause) / resume |
| `B1` | printer to host | ASCII | Firmware version |
| `B3` | printer to host | 10 bytes | Challenge. The host must answer with a signed `B3` frame. The signature is computed locally; no server is involved |

### Status codes in the `A1` reply

Observed in vendor UI strings: `08` low battery, `09` out of paper. More TBD.

### Print sequence

1. Optionally `A2` to set density.
2. `A9` with the row count.
3. Wait for the `A9` reply with status `00`.
4. Stream the 1-bit image rows to the data characteristic, pausing on `AE 10 70` and resuming on `AE 00 00`.
5. `AD` to finish.

Bit order: leftmost pixel in bit 0 (LSB first), 1 = black. **Verified** by a print on an MXW01 and independently by dave9123/MXW01-catprinter.

## Vendor app server checks

Fun Print posts the printer's name, address, serial and model to its own server before printing and refuses to print if the server rejects the device. This is a check inside the vendor app, not something the printer requires. open-thermal-print does not do it.

## `51 78` commands

Cross-checked three ways: the vendor app's frames, [NaitLee/Cat-Printer](https://github.com/NaitLee/Cat-Printer) and [rbaron/catprinter](https://github.com/rbaron/catprinter).

| Code | Meaning | Data | Status |
|---|---|---|---|
| `A1` | Feed paper | rows, 2 bytes LE (vendor sends `30 00` after a job) | all three agree on the bytes |
| `A2` | One bitmap row | 48 bytes, leftmost pixel in bit 0, 1 = black | open projects |
| `A3` | Get device state | `00` | all three |
| `A4` | Quality / 200 dpi | `32` | open projects |
| `A6` | Lattice start / end | `AA 55 17 38 44 5F 5F 5F 44 38 2C` / `AA 55 17 00 00 00 00 00 00 00 17` | **verified**: identical in vendor app and both projects |
| `A8` | Device info | `00` | open projects |
| `AE` | Flow control (printer to host) | `10 70` pause, `00 00` resume | vendor native code + Cat-Printer |
| `AF` | Heating energy | 2 bytes **little-endian** | **verified**, see below |
| `BD` | Print speed | 1 byte (vendor: `0A` during image, `19` after) | vendor + Cat-Printer |
| `BE` | Drawing mode | `00` image, `01` text | vendor + both projects |

**Energy byte order.** rbaron/catprinter sends `AF` big-endian, Cat-Printer little-endian. The vendor app's three density presets send `82 14`, `4C 1D`, `16 26`. Read little-endian these are 5250, 7500 and 9750, evenly spaced 2250 apart; big-endian they are not monotonic. Little-endian it is. Our frames reproduce the vendor bytes exactly, checksums included (`app/test/widget_test.dart`).

**Print sequence used by the app:** `A3`, `A4 32`, `AF energy`, `BE 00`, `BD 0A`, `A6 start`, `A2` rows, `BD 19`, `A6 end`, `A3`.

Not yet decoded: `A7`, `AE` as a command, `B7`–`BC`, `D0`–`D6`, `F0`–`F6`, `2C`.

## `22 21` label (gap) paper

From the vendor app's label module; **not yet verified on hardware**.

1. `B2 00`: learn. The printer feeds and streams 11-byte notifications; bytes 7..8 are the gap-sensor reading.
2. The vendor app keeps the last four readings and, once their standard deviation reaches 40, saves their average as the threshold.
3. Print with `A9` mode `01` instead of `00`. (Inferred: the vendor picks `01` from a flag that is set on its label path. Confirm on hardware.)
4. After the print completes (`AA`), send `AC <threshold hi> <threshold lo> 20` to feed to the next gap.
5. `AC 00` alone cancels a job.

[dave9123/MXW01-catprinter](https://github.com/dave9123/MXW01-catprinter) independently documents the same `A1`, `A2`, `A9`, `AD`, `AA` behaviour, characteristics `ae01`/`ae02`/`ae03`, and LSB-first rows. Its status payload: byte 6 state, 9 battery, 10 temperature, 12 error flag, 13 error code (1/9 no paper, 4 overheated, 8 low battery).
