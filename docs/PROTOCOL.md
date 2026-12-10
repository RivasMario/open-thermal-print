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

Bit order within each byte is being confirmed on hardware.

## Vendor app server checks

Fun Print posts the printer's name, address, serial and model to its own server before printing and refuses to print if the server rejects the device. This is a check inside the vendor app, not something the printer requires. open-thermal-print does not do it.

## `51 78` commands

Codes observed in use, by frequency. Meanings are still being decoded.

| Code | Meaning | Status |
|---|---|---|
| `A1` | | TBD |
| `A2` | | TBD |
| `A3` | | TBD |
| `A4` | | TBD |
| `A6` | | TBD |
| `A7` | | TBD |
| `A8` | | TBD |
| `AE` | | TBD |
| `AF` | | TBD |
| `B7`–`B9` | | TBD |
| `BB` | | TBD |
| `BC` | | TBD |
| `BD` | | TBD |
| `BE` | | TBD |
| `D0`–`D3`, `D6` | | TBD |
| `F0`–`F6` | | TBD |
| `2C` | | TBD |
