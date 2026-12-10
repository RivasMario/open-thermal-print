import pytest

from otp import imaging


def test_pack_rows_lsb_first_bit_order():
    # 384 px wide row = 48 bytes; set pixels 0, 7, 8, and 383.
    row = [False] * imaging.HEAD_WIDTH
    row[0] = True
    row[7] = True
    row[8] = True
    row[383] = True

    bmp = imaging.pack_rows([row], lsb_first=True)
    assert bmp.width == 384
    assert bmp.rows == 1
    assert bmp.row_bytes == 48
    assert len(bmp.data) == 48
    assert bmp.data[0] == (1 << 0) | (1 << 7)  # 0x81
    assert bmp.data[1] == (1 << 0)  # 0x01
    assert bmp.data[47] == (1 << 7)  # 0x80
    assert bmp.get_pixel(0, 0) is True
    assert bmp.get_pixel(1, 0) is False
    assert bmp.get_pixel(7, 0) is True
    assert bmp.get_pixel(8, 0) is True
    assert bmp.get_pixel(383, 0) is True


def test_pack_rows_msb_first_bit_order():
    row = [True, False, False, False, False, False, False, False]
    bmp = imaging.pack_rows([row], lsb_first=False)
    assert bmp.data == b"\x80"
    assert bmp.get_pixel(0, 0) is True
    assert bmp.get_pixel(7, 0) is False


@pytest.mark.parametrize("mode", ["floyd", "floyd-steinberg", "atkinson", "threshold"])
def test_dither_solids(mode):
    w, h = 16, 4
    black_bmp = imaging.dither_grayscale([0.0] * (w * h), w, h, dither=mode)
    assert black_bmp.data == b"\xff" * (2 * h)

    white_bmp = imaging.dither_grayscale([255.0] * (w * h), w, h, dither=mode)
    assert white_bmp.data == b"\x00" * (2 * h)


def test_dither_midgray_differs_between_modes():
    w, h = 64, 16
    mid = [128.0] * (w * h)
    # Threshold at 128 treats 128 as white (old < 128 is False).
    thresh = imaging.dither_grayscale(mid, w, h, dither="threshold")
    assert all(b == 0 for b in thresh.data)

    # Floyd-Steinberg and Atkinson both diffuse error and produce a ~50% dot pattern.
    fs = imaging.dither_grayscale(mid, w, h, dither="floyd-steinberg")
    atk = imaging.dither_grayscale(mid, w, h, dither="atkinson")
    fs_dots = sum(b.bit_count() for b in fs.data)
    atk_dots = sum(b.bit_count() for b in atk.data)
    assert 300 < fs_dots < 750
    assert 300 < atk_dots < 750
    assert fs.data != atk.data


def test_trim_blank_rows():
    blank = [False] * 16
    ink = [True] + [False] * 15
    rows = [blank] * 10 + [ink, blank, ink] + [blank] * 12
    bmp = imaging.pack_rows(rows)

    trimmed = imaging.trim_blank_rows(bmp, keep=2)
    assert trimmed.rows == 2 + 3 + 2
    assert trimmed.is_row_blank(0)
    assert trimmed.is_row_blank(1)
    assert not trimmed.is_row_blank(2)
    assert not trimmed.is_row_blank(4)
    assert trimmed.is_row_blank(5)

    tight = imaging.trim_blank_rows(bmp, keep=0)
    assert tight.rows == 3


def test_squeeze_blank_gaps():
    blank = [False] * 16
    ink = [True] + [False] * 15
    rows = [ink] + [blank] * 40 + [ink] + [blank] * 5 + [ink]
    bmp = imaging.pack_rows(rows)

    squeezed = imaging.squeeze_blank_gaps(bmp, max_gap=10)
    # 1 ink + 10 blank + 1 ink + 5 blank + 1 ink = 18 rows
    assert squeezed.rows == 18
    assert not squeezed.is_row_blank(0)
    assert not squeezed.is_row_blank(11)
    assert not squeezed.is_row_blank(17)


def test_append_feed_and_ascii_preview():
    row = [True] * 384
    bmp = imaging.pack_rows([row] * 24)
    fed = imaging.append_feed(bmp, 24)
    assert fed.rows == 48
    assert fed.is_row_blank(47)

    preview = imaging.ascii_preview(fed, max_cols=32)
    assert "#" in preview
    assert " " in preview
    assert preview.startswith("+")
    assert preview.isascii()


@pytest.mark.skipif(not imaging.HAS_PILLOW, reason="Pillow not installed")
def test_pillow_resize_alpha_and_preview_roundtrip(tmp_path):
    from PIL import Image, ImageDraw

    # Non-384px RGBA image with transparent margins and a black rectangle in the middle.
    src = Image.new("RGBA", (768, 400), (0, 0, 0, 0))
    draw = ImageDraw.Draw(src)
    draw.rectangle([100, 120, 668, 280], fill=(0, 0, 0, 255))
    img_path = tmp_path / "sample.png"
    src.save(img_path)

    bmp_trimmed = imaging.load_image(img_path, dither="threshold", trim=True, trim_keep=2)
    bmp_untrimmed = imaging.load_image(img_path, dither="threshold", trim=False, squeeze_gaps=False)

    assert bmp_trimmed.width == 384
    assert bmp_untrimmed.width == 384
    assert bmp_untrimmed.rows == 200  # 400 * (384 / 768)
    assert bmp_trimmed.rows < bmp_untrimmed.rows
    # Top edge of untrimmed was transparent -> composited to white paper.
    assert bmp_untrimmed.is_row_blank(0)

    # Preview PNG roundtrips back to identical bitmap.
    preview_path = tmp_path / "preview.png"
    imaging.save_preview_png(bmp_trimmed, preview_path)
    assert preview_path.exists()
    reloaded = imaging.load_image(preview_path, dither="threshold", trim=False, squeeze_gaps=False)
    assert reloaded == bmp_trimmed


@pytest.mark.skipif(not imaging.HAS_PILLOW, reason="Pillow not installed")
def test_pillow_prepare_text():
    bmp = imaging.prepare_text(
        "Hello open-thermal-print!\nSecond line with wrapping for a 384 pixel thermal head.",
        font_size=24,
        trim=True,
    )
    assert bmp.width == 384
    assert bmp.rows > 10
    assert any(bmp.data)
