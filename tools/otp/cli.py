"""Command-line interface (`otp`) for open-thermal-print."""

from __future__ import annotations

import argparse
import asyncio
import sys
from pathlib import Path
from typing import Sequence

from . import ble, frame, imaging


def _density_type(value: str) -> int:
    try:
        num = int(value)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"invalid density {value!r}: expected integer 1-100") from exc
    if not (1 <= num <= 100):
        raise argparse.ArgumentTypeError(f"density must be between 1 and 100, got {num}")
    return num


def _add_print_options(parser: argparse.ArgumentParser, *, default_dither: str) -> None:
    parser.add_argument("-d", "--device", help="Printer name or BLE address (auto-detects if omitted)")
    parser.add_argument(
        "--dialect",
        choices=("auto", "mxw01", "classic"),
        default="auto",
        help="Protocol dialect (default: auto)",
    )
    parser.add_argument(
        "--dither",
        choices=("floyd", "floyd-steinberg", "atkinson", "threshold"),
        default=default_dither,
        help=f"Dithering mode (default: {default_dither})",
    )
    parser.add_argument(
        "--density",
        type=_density_type,
        default=60,
        help="Print density / heat level 1-100 (default: 60)",
    )
    parser.add_argument(
        "--trim",
        action=argparse.BooleanOptionalAction,
        default=True,
        help="Trim blank top/bottom margins (default: --trim)",
    )
    parser.add_argument(
        "--squeeze",
        action=argparse.BooleanOptionalAction,
        default=True,
        help="Collapse tall vertical blank gaps (default: --squeeze)",
    )
    parser.add_argument(
        "--max-gap",
        type=int,
        default=24,
        help="Maximum consecutive blank rows kept when --squeeze is enabled (default: 24)",
    )
    parser.add_argument(
        "--feed-after",
        type=int,
        default=0,
        help="Extra blank rows appended after the image for tearing (default: 0)",
    )
    parser.add_argument(
        "--invert",
        action="store_true",
        help="Invert black and white before dithering",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Do not connect to a printer; render ASCII preview and summary only",
    )
    parser.add_argument(
        "--preview",
        metavar="OUT.PNG",
        help="Save a 1:1 black-and-white PNG preview of the packed thermal bitmap",
    )
    parser.add_argument(
        "--timeout",
        type=float,
        default=5.0,
        help="BLE scan timeout in seconds when resolving --device (default: 5)",
    )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="otp",
        description="Clean-room desktop CLI for 51 78 and 22 21 BLE thermal printers.",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    # scan
    p_scan = sub.add_parser("scan", help="Scan for nearby BLE thermal printers")
    p_scan.add_argument("-t", "--timeout", type=float, default=5.0, help="Scan duration in seconds (default: 5)")

    # print-image
    p_img = sub.add_parser("print-image", help="Dither and print an image file")
    p_img.add_argument("path", help="Path to an image file (PNG, JPEG, BMP, WebP, ...)")
    p_img.add_argument("--gamma", type=float, default=1.0, help="Gamma correction before dithering (default: 1.0)")
    _add_print_options(p_img, default_dither="floyd")

    # print-text
    p_txt = sub.add_parser("print-text", help="Render and print text (use @path or @- for file/stdin)")
    p_txt.add_argument("text", help="Text to print, @file to read from a file, or @- for stdin")
    p_txt.add_argument("--font-size", type=int, default=28, help="Font size in pixels (default: 28)")
    p_txt.add_argument("--font", dest="font_path", help="Optional path to a .ttf/.otf/.ttc font file")
    _add_print_options(p_txt, default_dither="threshold")

    # feed
    p_feed = sub.add_parser("feed", help="Advance thermal paper")
    p_feed.add_argument("--lines", type=int, default=48, help="Dot rows to feed (default: 48, ~6 mm)")
    p_feed.add_argument("-d", "--device", help="Printer name or BLE address")
    p_feed.add_argument("--dialect", choices=("auto", "mxw01", "classic"), default="auto")
    p_feed.add_argument("--timeout", type=float, default=5.0)

    # status
    p_status = sub.add_parser("status", help="Query printer status (battery, paper, temperature)")
    p_status.add_argument("-d", "--device", help="Printer name or BLE address")
    p_status.add_argument("--dialect", choices=("auto", "mxw01", "classic"), default="auto")
    p_status.add_argument("--timeout", type=float, default=5.0)

    # Low-level protocol helpers (preserved from original otp.ble CLI)
    p_gatt = sub.add_parser("gatt", help="Dump a printer's GATT services and characteristics")
    p_gatt.add_argument("address", help="BLE address or UUID")

    p_frame = sub.add_parser("frame", help="Build a hex protocol frame: otp frame A1 3000")
    p_frame.add_argument("code", help="Command code in hex, e.g. A1")
    p_frame.add_argument("data", nargs="?", default="", help="Optional payload hex bytes")
    p_frame.add_argument(
        "--dialect",
        choices=("classic", "mxw01"),
        default="classic",
        help="Frame magic dialect (default: classic = 51 78)",
    )

    p_send = sub.add_parser("send", help="Write raw hex frames and print notifications")
    p_send.add_argument("address")
    p_send.add_argument("write_uuid")
    p_send.add_argument("frames", nargs="+")
    p_send.add_argument("-n", "--notify")

    return parser


def _resolve_text_arg(arg: str) -> str:
    if arg == "@-":
        return sys.stdin.read()
    if arg.startswith("@"):
        return Path(arg[1:]).read_text(encoding="utf-8")
    return arg


def _finish_print_job(bitmap: imaging.Bitmap, args: argparse.Namespace) -> int:
    if args.feed_after > 0:
        bitmap = imaging.append_feed(bitmap, args.feed_after)

    if args.preview:
        out = imaging.save_preview_png(bitmap, args.preview)
        print(f"Saved preview: {out} ({bitmap.width}x{bitmap.rows} px)")

    if args.dry_run:
        mm = bitmap.rows / 8.0
        print(
            f"Dry run: {bitmap.width}x{bitmap.rows} px (~{mm:.1f} mm), "
            f"{len(bitmap.data)} bytes, dither={imaging.normalize_dither(args.dither)}, "
            f"density={args.density}, dialect={args.dialect}"
        )
        print(imaging.ascii_preview(bitmap))
        return 0

    asyncio.run(
        ble.print_bitmap(
            bitmap,
            device=args.device,
            dialect=args.dialect,
            density=args.density,
            timeout=args.timeout,
            log=print,
        )
    )
    return 0


def run(argv: Sequence[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    if args.command == "scan":
        printers = asyncio.run(ble.scan_printers(timeout=args.timeout))
        if not printers:
            print("No BLE thermal printers found.")
            return 0
        print(f"{'ADDRESS':<20} {'NAME':<18} {'RSSI':<6} {'DIALECT'}")
        for p in printers:
            rssi = str(p.rssi) if p.rssi is not None else "?"
            print(f"{p.address:<20} {p.name:<18} {rssi:<6} {p.dialect_label}")
        return 0

    if args.command == "print-image":
        bmp = imaging.load_image(
            args.path,
            dither=args.dither,
            gamma=args.gamma,
            trim=args.trim,
            squeeze_gaps=args.squeeze,
            max_gap=args.max_gap,
            invert=args.invert,
        )
        return _finish_print_job(bmp, args)

    if args.command == "print-text":
        text = _resolve_text_arg(args.text)
        bmp = imaging.prepare_text(
            text,
            font_size=args.font_size,
            font_path=args.font_path,
            dither=args.dither,
            trim=args.trim,
            squeeze_gaps=args.squeeze,
            max_gap=args.max_gap,
            invert=args.invert,
        )
        return _finish_print_job(bmp, args)

    if args.command == "feed":
        asyncio.run(
            ble.feed_paper(
                lines=args.lines,
                device=args.device,
                dialect=args.dialect,
                timeout=args.timeout,
                log=print,
            )
        )
        print(f"Fed {args.lines} dot rows (~{args.lines / 8.0:.1f} mm).")
        return 0

    if args.command == "status":
        info = asyncio.run(
            ble.query_status(
                device=args.device,
                dialect=args.dialect,
                timeout=args.timeout,
            )
        )
        print(f"Printer: {info['address']}  dialect={info['dialect_label']}")
        if info.get("raw_reply") is None:
            print("Status: no notification reply received")
        else:
            print(f"Reply:  {info['raw_reply']}")
            parsed = info.get("parsed")
            if isinstance(parsed, dict):
                for k, v in parsed.items():
                    if k != "raw":
                        print(f"  {k}: {v}")
        return 0

    if args.command == "gatt":
        asyncio.run(ble.gatt(args.address))
        return 0

    if args.command == "frame":
        magic = frame.MAGIC_MXW01 if args.dialect == "mxw01" else frame.MAGIC_CLASSIC
        built = frame.build(int(args.code, 16), bytes.fromhex(args.data), magic=magic)
        print(built.hex().upper())
        return 0

    if args.command == "send":
        asyncio.run(ble.send(args.address, args.write_uuid, args.notify, args.frames))
        return 0

    parser.error(f"Unknown command: {args.command}")
    return 2


def main(argv: Sequence[str] | None = None) -> None:
    try:
        raise SystemExit(run(argv))
    except (RuntimeError, ValueError, OSError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        raise SystemExit(1) from exc


if __name__ == "__main__":
    main()
