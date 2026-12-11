from types import SimpleNamespace

import pytest

from otp import ble, cli, frame, imaging


def test_detect_dialect():
    assert ble.detect_dialect("MXW01", []) == "mxw01"
    assert ble.detect_dialect("V5X-1234", []) == "mxw01"
    assert ble.detect_dialect("SC03h-0131", ["0000af30-0000-1000-8000-00805f9b34fb"]) == "classic"
    assert ble.detect_dialect("Unknown", ["0000af30-0000-1000-8000-00805f9b34fb"]) == "mxw01"
    assert ble.detect_dialect("GB01", ["0000ae30-0000-1000-8000-00805f9b34fb"]) == "classic"


def test_pick_characteristics_prefers_ae30_layout():
    svc = SimpleNamespace(
        uuid="0000ae30-0000-1000-8000-00805f9b34fb",
        characteristics=[
            SimpleNamespace(uuid="0000ae01-0000-1000-8000-00805f9b34fb", properties=["write-without-response"]),
            SimpleNamespace(uuid="0000ae02-0000-1000-8000-00805f9b34fb", properties=["notify"]),
            SimpleNamespace(uuid="0000ae03-0000-1000-8000-00805f9b34fb", properties=["write-without-response"]),
        ],
    )
    cmd, data, notify = ble.pick_characteristics([svc])
    assert cmd.startswith("0000ae01")
    assert data.startswith("0000ae03")
    assert notify and notify.startswith("0000ae02")


def test_build_classic_print_frames():
    bmp = imaging.Bitmap.blank(3)
    pre, packed, post = ble.build_classic_print_frames(bmp, density=50, chunk_size=180)
    assert len(pre) == 6
    assert pre[0] == frame.cat_status()
    assert pre[2] == frame.cat_energy(7500)
    assert pre[5] == frame.cat_lattice_start()
    assert len(post) == 3
    assert post[1] == frame.cat_lattice_end()
    # Each row frame is 8 + 48 = 56 bytes; 3 rows = 168 bytes -> fits in 1 chunk of 180.
    assert len(packed) == 1
    assert len(packed[0]) == 3 * 56


def test_cli_frame_classic_and_mxw01(capsys):
    assert cli.run(["frame", "A1", "3000"]) == 0
    assert capsys.readouterr().out.strip() == "5178A10002003000F9FF"

    assert cli.run(["frame", "--dialect", "mxw01", "A1", "00"]) == 0
    out = capsys.readouterr().out.strip()
    assert out.startswith("2221A100010000")
    assert out.endswith("FF")


def test_cli_scan_prints_detected_dialects(monkeypatch, capsys):
    async def fake_scan(timeout: float = 5.0):
        return [
            ble.DiscoveredPrinter("AA:BB:CC:DD:EE:01", "MXW01", -55, "mxw01", (ble.AF30_SERVICE,)),
            ble.DiscoveredPrinter("AA:BB:CC:DD:EE:02", "GB02", -70, "classic", ()),
        ]

    monkeypatch.setattr(ble, "scan_printers", fake_scan)
    assert cli.run(["scan", "--timeout", "2"]) == 0
    out = capsys.readouterr().out
    assert "MXW01" in out
    assert "22 21 (MXW01)" in out
    assert "GB02" in out
    assert "51 78 (classic)" in out


def test_cli_feed_and_status(monkeypatch, capsys):
    called = {}

    async def fake_feed(**kwargs):
        called["feed"] = kwargs

    async def fake_status(**kwargs):
        called["status"] = kwargs
        return {
            "address": "AA:BB:CC:DD:EE:01",
            "dialect": "mxw01",
            "dialect_label": "22 21 (MXW01)",
            "raw_reply": "22 21 a1 00 08 00 00 00 00 50 1e 00 00 00 00 ff",
            "parsed": {"state": 0, "battery": 80, "temperature": 30},
        }

    monkeypatch.setattr(ble, "feed_paper", fake_feed)
    monkeypatch.setattr(ble, "query_status", fake_status)

    assert cli.run(["feed", "--lines", "64", "--device", "MXW01", "--dialect", "mxw01"]) == 0
    assert called["feed"]["lines"] == 64
    assert called["feed"]["device"] == "MXW01"
    assert called["feed"]["dialect"] == "mxw01"
    assert "64 dot rows" in capsys.readouterr().out

    assert cli.run(["status", "--device", "MXW01"]) == 0
    out = capsys.readouterr().out
    assert "battery: 80" in out
    assert "temperature: 30" in out


def test_cli_density_validation():
    parser = cli.build_parser()
    with pytest.raises(SystemExit):
        parser.parse_args(["print-image", "a.png", "--density", "0"])
    with pytest.raises(SystemExit):
        parser.parse_args(["print-image", "a.png", "--density", "101"])


@pytest.mark.skipif(not imaging.HAS_PILLOW, reason="Pillow not installed")
def test_cli_print_image_and_text_dry_run(tmp_path, capsys):
    from PIL import Image, ImageDraw

    img = Image.new("RGB", (200, 120), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    draw.rectangle([20, 20, 180, 100], fill=(0, 0, 0))
    in_png = tmp_path / "in.png"
    img.save(in_png)

    prev_img = tmp_path / "out_img.png"
    assert (
        cli.run(
            [
                "print-image",
                str(in_png),
                "--dither",
                "atkinson",
                "--density",
                "75",
                "--no-trim",
                "--dry-run",
                "--preview",
                str(prev_img),
            ]
        )
        == 0
    )
    out = capsys.readouterr().out
    assert "Dry run: 384x" in out
    assert "dither=atkinson" in out
    assert prev_img.exists()

    txt_file = tmp_path / "note.txt"
    txt_file.write_text("Shopping list:\n- Coffee\n- Thermal paper rolls", encoding="utf-8")
    prev_txt = tmp_path / "out_txt.png"
    assert (
        cli.run(
            [
                "print-text",
                f"@{txt_file}",
                "--font-size",
                "30",
                "--dry-run",
                "--preview",
                str(prev_txt),
            ]
        )
        == 0
    )
    out2 = capsys.readouterr().out
    assert "Dry run: 384x" in out2
    assert prev_txt.exists()
