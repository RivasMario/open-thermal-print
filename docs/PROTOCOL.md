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

## Commands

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
