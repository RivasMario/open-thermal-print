"""Frame builder and parser for the 51 78 thermal printer protocol."""

MAGIC = b"\x51\x78"
END = 0xFF


def crc8(data: bytes) -> int:
    """CRC-8, polynomial 0x07, init 0x00, no reflection."""
    crc = 0
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = ((crc << 1) ^ 0x07) & 0xFF if crc & 0x80 else (crc << 1) & 0xFF
    return crc


def build(cmd: int, data: bytes = b"", type_: int = 0) -> bytes:
    """Build one frame: 51 78 cmd type len_lo len_hi data crc8 FF."""
    n = len(data)
    return MAGIC + bytes([cmd, type_, n & 0xFF, n >> 8]) + data + bytes([crc8(data), END])


def parse(frame: bytes) -> tuple[int, int, bytes]:
    """Parse one frame. Returns (cmd, type, data). Raises ValueError if malformed."""
    if len(frame) < 8 or frame[:2] != MAGIC:
        raise ValueError("bad magic or too short")
    cmd, type_, n = frame[2], frame[3], frame[4] | frame[5] << 8
    if len(frame) != 8 + n or frame[-1] != END:
        raise ValueError("bad length or end byte")
    data = frame[6:6 + n]
    if crc8(data) != frame[6 + n]:
        raise ValueError("bad crc")
    return cmd, type_, data
