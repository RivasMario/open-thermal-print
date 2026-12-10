import pytest

from otp import frame

KNOWN = [
    "5178A10002003000F9FF",
    "5178A1000200010015FF",
    "5178A6000100051BFF",
    "5178F50001000107FF",
]


@pytest.mark.parametrize("hexframe", KNOWN)
def test_roundtrip_known_frames(hexframe):
    raw = bytes.fromhex(hexframe)
    cmd, type_, data = frame.parse(raw)
    assert frame.build(cmd, data, type_) == raw


def test_bad_crc_rejected():
    with pytest.raises(ValueError):
        frame.parse(bytes.fromhex("5178A10002003000F8FF"))


def test_mxw01_frames_roundtrip():
    for raw, expected_cmd in [
        (frame.mxw_status(), 0xA1),
        (frame.mxw_density(60), 0xA2),
        (frame.mxw_start_print(320), 0xA9),
        (frame.mxw_finish_print(), 0xAD),
        (frame.mxw_cancel(), 0xAC),
    ]:
        assert raw[:2] == frame.MAGIC_MXW01
        cmd, type_, data = frame.parse(raw, magic=frame.MAGIC_MXW01)
        assert cmd == expected_cmd
        assert type_ == 0
        assert frame.build(cmd, data, type_, magic=frame.MAGIC_MXW01) == raw
        # Auto-magic parsing accepts 22 21 too.
        assert frame.parse(raw, magic=None) == (cmd, type_, data)


def test_classic_energy_and_commands():
    # Vendor presets: density 50 -> 7500 (0x1D4C LE -> 4C 1D).
    assert frame.cat_energy_for_density(50) == 7500
    ef = frame.cat_energy(7500)
    cmd, _, data = frame.parse(ef)
    assert cmd == 0xAF
    assert data == bytes([0x4C, 0x1D])

    # Feed 48 (0x0030) matches known vendor frame 5178A10002003000F9FF.
    assert frame.cat_feed(48) == bytes.fromhex("5178A10002003000F9FF")


def test_parse_mxw_status():
    payload = bytes([0x00, 0x00, 0x00, 85, 31, 0x00, 1, 9])
    parsed = frame.parse_mxw_status(payload)
    assert parsed["state"] == 0
    assert parsed["battery"] == 85
    assert parsed["temperature"] == 31
    assert parsed["error_flag"] is True
    assert parsed["error_code"] == 9
    assert parsed["error_text"] == "out of paper"
