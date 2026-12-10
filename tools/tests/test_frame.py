import pytest

from otp import frame

KNOWN = ["5178A10002003000F9FF", "5178A1000200010015FF", "5178A6000100051BFF", "5178F50001000107FF"]


@pytest.mark.parametrize("hexframe", KNOWN)
def test_roundtrip_known_frames(hexframe):
    raw = bytes.fromhex(hexframe)
    cmd, type_, data = frame.parse(raw)
    assert frame.build(cmd, data, type_) == raw


def test_bad_crc_rejected():
    with pytest.raises(ValueError):
        frame.parse(bytes.fromhex("5178A10002003000F8FF"))
