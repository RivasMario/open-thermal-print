"""Frame builder and parser for the 51 78 (classic) and 22 21 (MXW01) BLE thermal printer protocols."""

from __future__ import annotations

MAGIC = b"\x51\x78"
MAGIC_CLASSIC = b"\x51\x78"
MAGIC_MXW01 = b"\x22\x21"
END = 0xFF

LATTICE_START = bytes.fromhex("AA551738445F5F5F44382C")
LATTICE_END = bytes.fromhex("AA55170000000000000017")

MXW_ERROR_CODES: dict[int, str] = {
    0: "ok",
    1: "out of paper",
    4: "overheated",
    8: "low battery",
    9: "out of paper",
}


def crc8(data: bytes) -> int:
    """CRC-8, polynomial 0x07, init 0x00, no reflection."""
    crc = 0
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = ((crc << 1) ^ 0x07) & 0xFF if crc & 0x80 else (crc << 1) & 0xFF
    return crc


def build(cmd: int, data: bytes = b"", type_: int = 0, magic: bytes = MAGIC) -> bytes:
    """Build one frame: <magic:2> cmd type len_lo len_hi data crc8 FF."""
    if len(magic) != 2:
        raise ValueError("magic must be 2 bytes")
    n = len(data)
    if n > 0xFFFF:
        raise ValueError("payload too large")
    return magic + bytes([cmd & 0xFF, type_ & 0xFF, n & 0xFF, (n >> 8) & 0xFF]) + data + bytes([crc8(data), END])


def parse(frame: bytes, magic: bytes | None = MAGIC, verify_crc: bool = True) -> tuple[int, int, bytes]:
    """Parse one frame. Returns (cmd, type, data). Raises ValueError if malformed.

    Pass magic=None to accept either 51 78 or 22 21.
    """
    if len(frame) < 8:
        raise ValueError("bad magic or too short")
    header = frame[:2]
    if magic is None:
        if header not in (MAGIC_CLASSIC, MAGIC_MXW01):
            raise ValueError("bad magic or too short")
    elif header != magic:
        raise ValueError("bad magic or too short")
    cmd, type_, n = frame[2], frame[3], frame[4] | (frame[5] << 8)
    if len(frame) != 8 + n or frame[-1] != END:
        raise ValueError("bad length or end byte")
    data = frame[6 : 6 + n]
    if verify_crc and crc8(data) != frame[6 + n]:
        raise ValueError("bad crc")
    return cmd, type_, data


def parse_lenient(frame: bytes, magic: bytes | None = None) -> tuple[int, int, bytes] | None:
    """Parse a notification frame tolerating firmware that omits/mismatches CRC or trailing bytes."""
    if len(frame) < 7:
        return None
    header = frame[:2]
    if magic is None:
        if header not in (MAGIC_CLASSIC, MAGIC_MXW01):
            return None
    elif header != magic:
        return None
    cmd, type_, n = frame[2], frame[3], frame[4] | (frame[5] << 8)
    if len(frame) < 6 + n:
        return None
    return cmd, type_, frame[6 : 6 + n]


# ---------------------------------------------------------------------------
# 22 21 dialect (MXW01 / V5X family)
# ---------------------------------------------------------------------------

def mxw_status() -> bytes:
    """Request printer status (A1 00)."""
    return build(0xA1, b"\x00", magic=MAGIC_MXW01)


def mxw_density(level: int) -> bytes:
    """Set print density / heat level (A2 <level>, clamped 0..255)."""
    clamped = max(0, min(255, int(level)))
    return build(0xA2, bytes([clamped]), magic=MAGIC_MXW01)


def mxw_start_print(lines: int, mode: int = 0x00) -> bytes:
    """Start print job of `lines` rows (mode: 0x00=1-bit, 0x01=label, 0x02=gray)."""
    if lines < 0 or lines > 0xFFFF:
        raise ValueError("lines must be in 0..65535")
    payload = bytes([lines & 0xFF, (lines >> 8) & 0xFF, 0x30, mode & 0xFF])
    return build(0xA9, payload, magic=MAGIC_MXW01)


def mxw_finish_print() -> bytes:
    """Signal end of streamed bitmap rows and commit print (AD 00)."""
    return build(0xAD, b"\x00", magic=MAGIC_MXW01)


def mxw_cancel() -> bytes:
    """Cancel active print job (AC 00)."""
    return build(0xAC, b"\x00", magic=MAGIC_MXW01)


def parse_mxw_status(data: bytes) -> dict[str, int | str | bool]:
    """Decode an MXW01 A1 status reply payload (best-effort across firmware variants)."""
    info: dict[str, int | str | bool] = {"raw": data.hex(" ")}
    if len(data) >= 1:
        info["state"] = data[0]
    if len(data) >= 4:
        info["battery"] = data[3]
    if len(data) >= 5:
        info["temperature"] = data[4]
    if len(data) >= 7:
        info["error_flag"] = bool(data[6])
    if len(data) >= 8:
        code = data[7]
        info["error_code"] = code
        info["error_text"] = MXW_ERROR_CODES.get(code, f"code 0x{code:02x}")
    return info


# ---------------------------------------------------------------------------
# 51 78 dialect (classic "cat printer" family)
# ---------------------------------------------------------------------------

def cat_feed(rows: int) -> bytes:
    """Feed paper by `rows` dot rows (A1 <rows LE>)."""
    if rows < 0 or rows > 0xFFFF:
        raise ValueError("rows must be in 0..65535")
    return build(0xA1, bytes([rows & 0xFF, (rows >> 8) & 0xFF]), magic=MAGIC_CLASSIC)


def cat_row(row_bytes: bytes) -> bytes:
    """Encode one 48-byte 1-bit bitmap row (A2)."""
    return build(0xA2, row_bytes, magic=MAGIC_CLASSIC)


def cat_status() -> bytes:
    """Request device state (A3 00)."""
    return build(0xA3, b"\x00", magic=MAGIC_CLASSIC)


def cat_quality_200dpi() -> bytes:
    """Select standard 200 dpi quality (A4 32)."""
    return build(0xA4, b"\x32", magic=MAGIC_CLASSIC)


def cat_lattice_start() -> bytes:
    """Send lattice start sequence (A6)."""
    return build(0xA6, LATTICE_START, magic=MAGIC_CLASSIC)


def cat_lattice_end() -> bytes:
    """Send lattice end sequence (A6)."""
    return build(0xA6, LATTICE_END, magic=MAGIC_CLASSIC)


def cat_energy(energy: int) -> bytes:
    """Set heating energy, 2 bytes little-endian (AF)."""
    e = max(0, min(0xFFFF, int(energy)))
    return build(0xAF, bytes([e & 0xFF, (e >> 8) & 0xFF]), magic=MAGIC_CLASSIC)


def cat_energy_for_density(density: int) -> int:
    """Map 1..100 density to heating energy (50 -> 7500, matching vendor middle preset)."""
    clamped = max(0, min(100, int(density)))
    return max(3000, min(12000, 3000 + clamped * 90))


def cat_speed(speed: int) -> bytes:
    """Set print feed speed (BD)."""
    return build(0xBD, bytes([speed & 0xFF]), magic=MAGIC_CLASSIC)


def cat_image_mode() -> bytes:
    """Select image drawing mode (BE 00)."""
    return build(0xBE, b"\x00", magic=MAGIC_CLASSIC)
