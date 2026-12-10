"""Clean-room 384 px thermal image pipeline: resize, trim, squeeze gaps, dither, pack, preview."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Any, Sequence

try:
    from PIL import Image, ImageDraw, ImageFont, ImageOps

    HAS_PILLOW = True
except ImportError:  # pragma: no cover - exercised when pillow is absent
    Image = None  # type: ignore[assignment]
    ImageDraw = None  # type: ignore[assignment]
    ImageFont = None  # type: ignore[assignment]
    ImageOps = None  # type: ignore[assignment]
    HAS_PILLOW = False

HEAD_WIDTH = 384
ROW_BYTES = HEAD_WIDTH // 8

DITHER_MODES = ("floyd-steinberg", "atkinson", "threshold")
_DITHER_ALIASES = {
    "floyd": "floyd-steinberg",
    "floyd-steinberg": "floyd-steinberg",
    "fs": "floyd-steinberg",
    "atkinson": "atkinson",
    "threshold": "threshold",
}

# Candidate monospace/sans fonts across Linux, macOS, and Windows.
_FALLBACK_FONTS = (
    "DejaVuSans.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
    "/System/Library/Fonts/Helvetica.ttc",
    "/Library/Fonts/Arial.ttf",
    "C:/Windows/Fonts/segoeui.ttf",
    "C:/Windows/Fonts/arial.ttf",
    "C:/Windows/Fonts/consola.ttf",
)


def _require_pillow() -> None:
    if not HAS_PILLOW:
        raise RuntimeError(
            "Pillow is required for image/PNG/text rendering. Install it with: pip install pillow"
        )


def normalize_dither(mode: str) -> str:
    """Normalize a dithering mode name (accepts 'floyd' alias for 'floyd-steinberg')."""
    key = mode.strip().lower()
    if key not in _DITHER_ALIASES:
        raise ValueError(f"Unsupported dither mode {mode!r}; choose from {', '.join(DITHER_MODES)}")
    return _DITHER_ALIASES[key]


@dataclass(frozen=True)
class Bitmap:
    """Packed 1-bit thermal bitmap: `rows` x (`width // 8`) bytes, 1 = black."""

    width: int
    rows: int
    data: bytes
    lsb_first: bool = True

    def __post_init__(self) -> None:
        if self.width <= 0 or self.width % 8 != 0:
            raise ValueError(f"Bitmap width must be a positive multiple of 8, got {self.width}")
        if self.rows < 0:
            raise ValueError(f"Bitmap rows must be non-negative, got {self.rows}")
        expected = self.rows * (self.width // 8)
        if len(self.data) != expected:
            raise ValueError(f"Expected {expected} bytes for {self.width}x{self.rows}, got {len(self.data)}")

    @property
    def row_bytes(self) -> int:
        return self.width // 8

    def row(self, index: int) -> bytes:
        rb = self.row_bytes
        start = index * rb
        return self.data[start : start + rb]

    def is_row_blank(self, index: int) -> bool:
        return not any(self.row(index))

    def get_pixel(self, x: int, y: int) -> bool:
        """Return True if pixel (x, y) is black (printed dot)."""
        if not (0 <= x < self.width and 0 <= y < self.rows):
            raise IndexError(f"Pixel ({x}, {y}) out of range for {self.width}x{self.rows}")
        byte = self.data[y * self.row_bytes + (x >> 3)]
        bit = (x & 7) if self.lsb_first else (7 - (x & 7))
        return bool((byte >> bit) & 1)

    @classmethod
    def blank(cls, rows: int, width: int = HEAD_WIDTH, lsb_first: bool = True) -> "Bitmap":
        return cls(width=width, rows=rows, data=bytes(rows * (width // 8)), lsb_first=lsb_first)


def pack_rows(bool_rows: Sequence[Sequence[bool]], *, lsb_first: bool = True) -> Bitmap:
    """Pack a 2D sequence of booleans (True = black) into a 1-bit Bitmap.

    Both MXW01 (`22 21`) and classic (`51 78`) printers expect LSB-first bytes
    (leftmost pixel in bit 0, 1 = black).
    """
    if not bool_rows:
        return Bitmap(HEAD_WIDTH, 0, b"", lsb_first=lsb_first)
    width = len(bool_rows[0])
    if width == 0 or width % 8 != 0:
        raise ValueError(f"Row width must be a positive multiple of 8, got {width}")
    rb = width // 8
    out = bytearray(len(bool_rows) * rb)
    for y, row in enumerate(bool_rows):
        if len(row) != width:
            raise ValueError(f"Inconsistent row width at y={y}: expected {width}, got {len(row)}")
        row_offset = y * rb
        for x, black in enumerate(row):
            if black:
                bit = (x & 7) if lsb_first else (7 - (x & 7))
                out[row_offset + (x >> 3)] |= 1 << bit
    return Bitmap(width=width, rows=len(bool_rows), data=bytes(out), lsb_first=lsb_first)


def dither_grayscale(
    pixels: Sequence[float],
    width: int,
    height: int,
    *,
    dither: str = "floyd-steinberg",
    threshold: int = 128,
    lsb_first: bool = True,
) -> Bitmap:
    """Dither a row-major grayscale luminance buffer (0=black..255=white) into a packed 1-bit Bitmap."""
    if width <= 0 or width % 8 != 0:
        raise ValueError(f"Width must be a positive multiple of 8, got {width}")
    if height < 0:
        raise ValueError(f"Height must be non-negative, got {height}")
    if len(pixels) != width * height:
        raise ValueError(f"Expected {width * height} pixels, got {len(pixels)}")

    mode = normalize_dither(dither)
    rb = width // 8
    out = bytearray(height * rb)
    if height == 0:
        return Bitmap(width=width, rows=0, data=b"", lsb_first=lsb_first)

    buf = [float(v) for v in pixels]

    for y in range(height):
        row_start = y * width
        out_row = y * rb
        for x in range(width):
            idx = row_start + x
            old = buf[idx]
            black = old < threshold
            if black:
                bit = (x & 7) if lsb_first else (7 - (x & 7))
                out[out_row + (x >> 3)] |= 1 << bit

            if mode == "threshold":
                continue

            err = old - (0.0 if black else 255.0)
            if mode == "floyd-steinberg":
                if x + 1 < width:
                    buf[idx + 1] += err * (7.0 / 16.0)
                if y + 1 < height:
                    next_row = idx + width
                    if x > 0:
                        buf[next_row - 1] += err * (3.0 / 16.0)
                    buf[next_row] += err * (5.0 / 16.0)
                    if x + 1 < width:
                        buf[next_row + 1] += err * (1.0 / 16.0)
            elif mode == "atkinson":
                share = err * 0.125  # 1/8 to 6 neighbors (6/8 diffused)
                if x + 1 < width:
                    buf[idx + 1] += share
                if x + 2 < width:
                    buf[idx + 2] += share
                if y + 1 < height:
                    next_row = idx + width
                    if x > 0:
                        buf[next_row - 1] += share
                    buf[next_row] += share
                    if x + 1 < width:
                        buf[next_row + 1] += share
                if y + 2 < height:
                    buf[idx + 2 * width] += share

    return Bitmap(width=width, rows=height, data=bytes(out), lsb_first=lsb_first)


def trim_blank_rows(bitmap: Bitmap, keep: int = 4) -> Bitmap:
    """Remove leading and trailing blank rows, keeping up to `keep` blank rows of margin."""
    if bitmap.rows == 0:
        return bitmap
    keep = max(0, keep)
    top = 0
    while top < bitmap.rows and bitmap.is_row_blank(top):
        top += 1
    if top == bitmap.rows:
        return bitmap
    bottom = bitmap.rows - 1
    while bottom > top and bitmap.is_row_blank(bottom):
        bottom -= 1

    start = max(0, top - keep)
    end = min(bitmap.rows - 1, bottom + keep)
    rb = bitmap.row_bytes
    return Bitmap(
        width=bitmap.width,
        rows=end - start + 1,
        data=bitmap.data[start * rb : (end + 1) * rb],
        lsb_first=bitmap.lsb_first,
    )


def squeeze_blank_gaps(bitmap: Bitmap, max_gap: int = 24) -> Bitmap:
    """Collapse any consecutive run of blank rows longer than `max_gap` down to `max_gap` rows."""
    if bitmap.rows == 0 or max_gap < 0:
        return bitmap
    rb = bitmap.row_bytes
    out = bytearray()
    run = 0
    for r in range(bitmap.rows):
        row_bytes = bitmap.data[r * rb : (r + 1) * rb]
        if any(row_bytes):
            run = 0
            out.extend(row_bytes)
        else:
            run += 1
            if run <= max_gap:
                out.extend(row_bytes)
    return Bitmap(
        width=bitmap.width,
        rows=len(out) // rb,
        data=bytes(out),
        lsb_first=bitmap.lsb_first,
    )


def append_feed(bitmap: Bitmap, rows: int) -> Bitmap:
    """Append `rows` blank dot rows at the end of a bitmap."""
    if rows <= 0:
        return bitmap
    return Bitmap(
        width=bitmap.width,
        rows=bitmap.rows + rows,
        data=bitmap.data + bytes(rows * bitmap.row_bytes),
        lsb_first=bitmap.lsb_first,
    )


def ascii_preview(
    bitmap: Bitmap,
    *,
    max_cols: int = 96,
    max_rows: int = 60,
    border: bool = True,
) -> str:
    """Render an ASCII terminal preview of a Bitmap (safe on all encodings including Windows cp1252)."""
    if bitmap.rows == 0:
        return "(empty bitmap: 0 rows)"

    cols = max(1, min(bitmap.width, max_cols))
    # Thermal dots are square, while terminal cells are ~2x taller than wide.
    target_rows = max(1, round(bitmap.rows * (cols / bitmap.width) * 0.5))
    truncated = target_rows > max_rows
    render_rows = min(target_rows, max_rows)

    cell_w = bitmap.width / cols
    cell_h = (bitmap.rows / target_rows) if target_rows > 0 else 1.0

    lines: list[str] = []
    if border:
        lines.append("+" + "-" * cols + "+")

    for ry in range(render_rows):
        y0 = int(ry * cell_h)
        y1 = max(y0 + 1, min(bitmap.rows, int((ry + 1) * cell_h)))
        chars: list[str] = []
        for rx in range(cols):
            x0 = int(rx * cell_w)
            x1 = max(x0 + 1, min(bitmap.width, int((rx + 1) * cell_w)))
            dark = 0
            total = (y1 - y0) * (x1 - x0)
            for y in range(y0, y1):
                for x in range(x0, x1):
                    if bitmap.get_pixel(x, y):
                        dark += 1
            ratio = dark / total
            if ratio >= 0.55:
                chars.append("#")
            elif ratio >= 0.25:
                chars.append("+")
            elif ratio > 0.0:
                chars.append(".")
            else:
                chars.append(" ")
        row_str = "".join(chars)
        lines.append(f"|{row_str}|" if border else row_str)

    if border:
        lines.append("+" + "-" * cols + "+")
    if truncated:
        lines.append(f"... truncated preview ({bitmap.width}x{bitmap.rows} px total)")
    return "\n".join(lines)


# ---------------------------------------------------------------------------
# Pillow-backed image & text helpers
# ---------------------------------------------------------------------------

def _load_font(font_size: int, font_path: str | None = None) -> Any:
    _require_pillow()
    if font_path:
        return ImageFont.truetype(font_path, size=font_size)
    for candidate in _FALLBACK_FONTS:
        try:
            return ImageFont.truetype(candidate, size=font_size)
        except OSError:
            continue
    # Pillow >= 10.1 accepts size= on load_default().
    try:
        return ImageFont.load_default(size=font_size)
    except TypeError:  # pragma: no cover - Pillow < 10.1 fallback
        return ImageFont.load_default()


def prepare_pil_image(
    src: Any,
    *,
    width: int = HEAD_WIDTH,
    dither: str = "floyd-steinberg",
    gamma: float = 1.0,
    threshold: int = 128,
    trim: bool = True,
    trim_keep: int = 4,
    squeeze_gaps: bool = True,
    max_gap: int = 24,
    invert: bool = False,
    lsb_first: bool = True,
) -> Bitmap:
    """Convert a Pillow Image into a 384 px wide thermal Bitmap."""
    _require_pillow()
    if width <= 0 or width % 8 != 0:
        raise ValueError(f"Target width must be a positive multiple of 8, got {width}")

    img = ImageOps.exif_transpose(src)
    # Composite transparency onto white paper.
    if img.mode in ("RGBA", "LA") or (img.mode == "P" and "transparency" in img.info):
        rgba = img.convert("RGBA")
        bg = Image.new("RGBA", rgba.size, (255, 255, 255, 255))
        img = Image.alpha_composite(bg, rgba).convert("RGB")
    elif img.mode != "L":
        img = img.convert("RGB")

    if img.width != width:
        new_h = max(1, round(img.height * (width / img.width)))
        img = img.resize((width, new_h), Image.Resampling.LANCZOS)

    gray = img.convert("L")
    raw_bytes = gray.tobytes()

    if gamma == 1.0 and not invert:
        pixels: list[float] = [float(b) for b in raw_bytes]
    else:
        lut = [0.0] * 256
        for i in range(256):
            v = (255 - i) if invert else i
            lut[i] = 255.0 * ((v / 255.0) ** gamma) if gamma != 1.0 else float(v)
        pixels = [lut[b] for b in raw_bytes]

    bmp = dither_grayscale(
        pixels,
        width=gray.width,
        height=gray.height,
        dither=dither,
        threshold=threshold,
        lsb_first=lsb_first,
    )
    if trim:
        bmp = trim_blank_rows(bmp, keep=trim_keep)
    if squeeze_gaps:
        bmp = squeeze_blank_gaps(bmp, max_gap=max_gap)
    return bmp


def load_image(
    path: str | Path,
    *,
    width: int = HEAD_WIDTH,
    dither: str = "floyd-steinberg",
    gamma: float = 1.0,
    threshold: int = 128,
    trim: bool = True,
    trim_keep: int = 4,
    squeeze_gaps: bool = True,
    max_gap: int = 24,
    invert: bool = False,
    lsb_first: bool = True,
) -> Bitmap:
    """Open an image file and prepare it for 384 px thermal printing."""
    _require_pillow()
    with Image.open(path) as img:
        return prepare_pil_image(
            img,
            width=width,
            dither=dither,
            gamma=gamma,
            threshold=threshold,
            trim=trim,
            trim_keep=trim_keep,
            squeeze_gaps=squeeze_gaps,
            max_gap=max_gap,
            invert=invert,
            lsb_first=lsb_first,
        )


def _wrap_text(text: str, font: Any, max_width: int) -> list[str]:
    """Word-wrap text to fit within `max_width` pixels."""
    wrapped: list[str] = []
    for paragraph in text.splitlines() or [""]:
        if not paragraph.strip():
            wrapped.append("")
            continue
        words = paragraph.split(" ")
        current = ""
        for word in words:
            candidate = word if not current else f"{current} {word}"
            bbox = font.getbbox(candidate)
            w = bbox[2] - bbox[0]
            if w <= max_width or not current:
                if w <= max_width:
                    current = candidate
                else:
                    # Break an overlong word character by character.
                    chunk = ""
                    for ch in word:
                        trial = chunk + ch
                        tb = font.getbbox(trial)
                        if (tb[2] - tb[0]) <= max_width or not chunk:
                            chunk = trial
                        else:
                            wrapped.append(chunk)
                            chunk = ch
                    current = chunk
            else:
                wrapped.append(current)
                current = word
        if current:
            wrapped.append(current)
    return wrapped or [""]


def render_text_image(
    text: str,
    *,
    width: int = HEAD_WIDTH,
    font_size: int = 28,
    font_path: str | None = None,
    padding: int = 8,
    line_spacing: int = 6,
) -> Any:
    """Render wrapped black text onto a white `width`-pixel Pillow grayscale Image."""
    _require_pillow()
    font = _load_font(font_size, font_path)
    lines = _wrap_text(text, font, max_width=max(16, width - 2 * padding))

    sample_bbox = font.getbbox("Ag")
    base_h = max(font_size, sample_bbox[3] - sample_bbox[1])

    heights: list[int] = []
    for line in lines:
        if line:
            b = font.getbbox(line)
            heights.append(max(base_h, b[3] - b[1]))
        else:
            heights.append(max(8, base_h // 2))

    total_h = padding * 2 + sum(heights) + line_spacing * max(0, len(lines) - 1)
    canvas = Image.new("L", (width, max(1, total_h)), color=255)
    draw = ImageDraw.Draw(canvas)

    y = padding
    for line, lh in zip(lines, heights):
        if line:
            draw.text((padding, y), line, fill=0, font=font)
        y += lh + line_spacing
    return canvas


def prepare_text(
    text: str,
    *,
    width: int = HEAD_WIDTH,
    font_size: int = 28,
    font_path: str | None = None,
    dither: str = "threshold",
    trim: bool = True,
    trim_keep: int = 4,
    squeeze_gaps: bool = True,
    max_gap: int = 24,
    invert: bool = False,
    lsb_first: bool = True,
) -> Bitmap:
    """Render text and convert it into a packed 1-bit thermal Bitmap."""
    img = render_text_image(text, width=width, font_size=font_size, font_path=font_path)
    return prepare_pil_image(
        img,
        width=width,
        dither=dither,
        trim=trim,
        trim_keep=trim_keep,
        squeeze_gaps=squeeze_gaps,
        max_gap=max_gap,
        invert=invert,
        lsb_first=lsb_first,
    )


def bitmap_to_pil(bitmap: Bitmap) -> Any:
    """Unpack a 1-bit Bitmap back into a grayscale Pillow Image (0=black, 255=white)."""
    _require_pillow()
    out = bytearray(bitmap.width * bitmap.rows)
    rb = bitmap.row_bytes
    for y in range(bitmap.rows):
        row_in = y * rb
        row_out = y * bitmap.width
        for bx in range(rb):
            byte = bitmap.data[row_in + bx]
            base_x = row_out + (bx << 3)
            if bitmap.lsb_first:
                for bit in range(8):
                    out[base_x + bit] = 0 if (byte >> bit) & 1 else 255
            else:
                for bit in range(8):
                    out[base_x + bit] = 0 if (byte >> (7 - bit)) & 1 else 255
    return Image.frombytes("L", (bitmap.width, bitmap.rows), bytes(out))


def save_preview_png(bitmap: Bitmap, path: str | Path) -> Path:
    """Save a crisp 1:1 black-and-white PNG preview of `bitmap`."""
    _require_pillow()
    out_path = Path(path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    img = bitmap_to_pil(bitmap)
    img.save(out_path, format="PNG")
    return out_path
