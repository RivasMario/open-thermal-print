"""BLE transport for 22 21 (MXW01) and 51 78 (classic) thermal printers via bleak."""

from __future__ import annotations

import asyncio
from dataclasses import dataclass
from typing import Any, Callable, Iterable

from . import frame
from .imaging import Bitmap

# Services known to carry the 51 78 / 22 21 protocols (see docs/PROTOCOL.md).
AF30_SERVICE = "0000af30-0000-1000-8000-00805f9b34fb"
KNOWN_SERVICES = {
    f"0000{s}-0000-1000-8000-00805f9b34fb"
    for s in ("ae30", "af30", "ff00", "200a", "ae00", "ab00", "ae80")
} | {"49535343-fe7d-4ae5-8fa9-9fafd205e455"}

MXW_NAME_PREFIXES = ("MXW01", "MXW009", "MXW010", "V5X")

DIALECT_LABELS = {
    "mxw01": "22 21 (MXW01)",
    "classic": "51 78 (classic)",
}


def _import_bleak() -> tuple[Any, Any]:
    try:
        from bleak import BleakClient, BleakScanner
    except ImportError as exc:  # pragma: no cover - exercised only without bleak
        raise RuntimeError(
            "bleak is required for BLE operations. Install it with: pip install bleak"
        ) from exc
    return BleakClient, BleakScanner


@dataclass(frozen=True)
class DiscoveredPrinter:
    address: str
    name: str
    rssi: int | None
    dialect: str  # "mxw01" or "classic"
    service_uuids: tuple[str, ...] = ()

    @property
    def dialect_label(self) -> str:
        return DIALECT_LABELS.get(self.dialect, self.dialect)


CLASSIC_NAME_PREFIXES = ("SC03", "X6", "X5", "GB0", "GT0", "MX0", "V5G")


def detect_dialect(name: str | None, service_uuids: Iterable[str] = ()) -> str:
    """Detect printer protocol dialect ('mxw01' for 22 21, 'classic' for 51 78)."""
    upper = (name or "").strip().upper()
    if any(upper.startswith(prefix) for prefix in MXW_NAME_PREFIXES):
        return "mxw01"
    if any(upper.startswith(prefix) for prefix in CLASSIC_NAME_PREFIXES):
        return "classic"
    uuids = {u.lower() for u in service_uuids}
    if AF30_SERVICE in uuids:
        return "mxw01"
    return "classic"


def normalize_dialect(dialect: str) -> str:
    d = dialect.strip().lower()
    if d in ("auto", "mxw01", "classic"):
        return d
    if d in ("mxw", "2221", "22 21"):
        return "mxw01"
    if d in ("cat", "5178", "51 78"):
        return "classic"
    raise ValueError(f"Unsupported dialect {dialect!r}; choose from auto, mxw01, classic")


def chunk_bytes(data: bytes, chunk_size: int = 180) -> list[bytes]:
    """Split `data` into BLE write-sized chunks."""
    size = max(20, min(240, chunk_size))
    return [data[i : i + size] for i in range(0, len(data), size)]


def build_classic_print_frames(
    bitmap: Bitmap,
    *,
    density: int = 60,
    chunk_size: int = 180,
) -> tuple[list[bytes], list[bytes], list[bytes]]:
    """Build (preamble, packed_row_writes, postamble) for the 51 78 classic protocol."""
    energy = frame.cat_energy_for_density(density)
    preamble = [
        frame.cat_status(),
        frame.cat_quality_200dpi(),
        frame.cat_energy(energy),
        frame.cat_image_mode(),
        frame.cat_speed(0x0A),
        frame.cat_lattice_start(),
    ]
    size = max(20, min(240, chunk_size))
    packed: list[bytes] = []
    buf = bytearray()
    for r in range(bitmap.rows):
        row_frame = frame.cat_row(bitmap.row(r))
        if buf and len(buf) + len(row_frame) > size:
            packed.append(bytes(buf))
            buf.clear()
        buf.extend(row_frame)
    if buf:
        packed.append(bytes(buf))

    postamble = [
        frame.cat_speed(0x19),
        frame.cat_lattice_end(),
        frame.cat_status(),
    ]
    return preamble, packed, postamble


def pick_characteristics(services: Any) -> tuple[str, str, str | None]:
    """Select (cmd_uuid, data_uuid, notify_uuid) matching docs/PROTOCOL.md layouts."""
    cmd_uuid: str | None = None
    data_uuid: str | None = None
    notify_uuid: str | None = None

    def is_writable(ch: Any) -> bool:
        props = set(ch.properties)
        return "write-without-response" in props or "write" in props

    def is_notifiable(ch: Any) -> bool:
        props = set(ch.properties)
        return "notify" in props or "indicate" in props

    # Pass 1: well-known layout in known services (xx01 cmd, xx02 notify, xx03 bulk data).
    for svc in services:
        if svc.uuid.lower() not in KNOWN_SERVICES:
            continue
        by_suffix: dict[str, Any] = {}
        for ch in svc.characteristics:
            short = ch.uuid.lower()[4:8]
            by_suffix[short[-2:]] = ch
        c1 = by_suffix.get("01")
        c2 = by_suffix.get("02")
        c3 = by_suffix.get("03")
        if c1 is not None and is_writable(c1):
            cmd_uuid = c1.uuid
            if c2 is not None and is_notifiable(c2):
                notify_uuid = c2.uuid
            if c3 is not None and is_writable(c3):
                data_uuid = c3.uuid
            break

    # Pass 2: fallback within known services, then anywhere.
    for known_only in (True, False):
        for svc in services:
            if known_only and svc.uuid.lower() not in KNOWN_SERVICES:
                continue
            for ch in svc.characteristics:
                if cmd_uuid is None and is_writable(ch):
                    cmd_uuid = ch.uuid
                if notify_uuid is None and is_notifiable(ch):
                    notify_uuid = ch.uuid

    if cmd_uuid is None:
        raise RuntimeError("No writable GATT characteristic found on printer")
    return cmd_uuid, data_uuid or cmd_uuid, notify_uuid


async def scan_printers(timeout: float = 5.0) -> list[DiscoveredPrinter]:
    """Scan for nearby BLE thermal printers and classify their protocol dialect."""
    _, BleakScanner = _import_bleak()
    found = await BleakScanner.discover(timeout=timeout, return_adv=True)
    printers: list[DiscoveredPrinter] = []
    for dev, adv in found.values():
        uuids = sorted({u.lower() for u in (adv.service_uuids or ())})
        name = adv.local_name or dev.name or ""
        is_known_svc = bool(set(uuids) & KNOWN_SERVICES)
        is_known_name = any(name.upper().startswith(p) for p in MXW_NAME_PREFIXES)
        if is_known_svc or is_known_name:
            printers.append(
                DiscoveredPrinter(
                    address=dev.address,
                    name=name or "?",
                    rssi=adv.rssi,
                    dialect=detect_dialect(name, uuids),
                    service_uuids=tuple(uuids),
                )
            )
    printers.sort(key=lambda p: (-(p.rssi if p.rssi is not None else -999), p.address))
    return printers


async def scan(timeout: float = 5.0) -> None:
    """Print nearby BLE thermal printers (legacy helper)."""
    for p in await scan_printers(timeout=timeout):
        rssi_s = f"rssi={p.rssi}" if p.rssi is not None else "rssi=?"
        print(f"{p.address}  {p.name:<16} {rssi_s:<10} dialect={p.dialect_label}  {list(p.service_uuids)}")


async def resolve_printer(
    device: str | None = None,
    *,
    dialect: str = "auto",
    timeout: float = 5.0,
) -> tuple[str, str]:
    """Resolve a target printer (address, dialect) from a name, address, or auto-scan."""
    norm_dialect = normalize_dialect(dialect)
    printers = await scan_printers(timeout=timeout)

    if device is None:
        if not printers:
            raise RuntimeError(
                "No BLE thermal printers found. Turn the printer on or specify --device NAME_OR_ADDR."
            )
        chosen = printers[0]
        return chosen.address, chosen.dialect if norm_dialect == "auto" else norm_dialect

    needle = device.strip().lower()
    for p in printers:
        if p.address.lower() == needle or p.name.lower() == needle:
            return p.address, p.dialect if norm_dialect == "auto" else norm_dialect
    for p in printers:
        if needle in p.name.lower() or needle in p.address.lower():
            return p.address, p.dialect if norm_dialect == "auto" else norm_dialect

    # Fallback: treat argument as a direct BLE address / UUID (macOS uses UUIDs).
    guessed = detect_dialect(device, ()) if norm_dialect == "auto" else norm_dialect
    return device, guessed


async def gatt(address: str) -> None:
    """Dump GATT services and characteristics of a BLE peripheral."""
    BleakClient, _ = _import_bleak()
    async with BleakClient(address, timeout=20) as client:
        for svc in client.services:
            print("service", svc.uuid)
            for ch in svc.characteristics:
                print("  ", ch.uuid, ",".join(ch.properties))


async def send(address: str, write_uuid: str, notify_uuid: str | None, hexframes: list[str]) -> None:
    """Write raw hex frames to a characteristic and print incoming notifications."""
    BleakClient, _ = _import_bleak()
    async with BleakClient(address, timeout=20) as client:
        if notify_uuid:
            await client.start_notify(notify_uuid, lambda _, d: print("<-", bytes(d).hex(" ")))
        for h in hexframes:
            data = bytes.fromhex(h)
            print("->", data.hex(" "))
            await client.write_gatt_char(write_uuid, data, response=False)
            await asyncio.sleep(0.3)
        await asyncio.sleep(1.5)


async def print_bitmap(
    bitmap: Bitmap,
    *,
    device: str | None = None,
    dialect: str = "auto",
    density: int = 60,
    timeout: float = 5.0,
    log: Callable[[str], None] | None = None,
) -> None:
    """Connect to a printer and print a packed 384 px 1-bit Bitmap."""
    BleakClient, _ = _import_bleak()
    address, resolved_dialect = await resolve_printer(device, dialect=dialect, timeout=timeout)
    emit = log or (lambda _msg: None)
    emit(f"Connecting to {address} ({DIALECT_LABELS.get(resolved_dialect, resolved_dialect)})...")

    async with BleakClient(address, timeout=20) as client:
        cmd_uuid, data_uuid, notify_uuid = pick_characteristics(client.services)
        # Re-check dialect from discovered GATT services when auto-detecting a direct address.
        if normalize_dialect(dialect) == "auto":
            svc_uuids = [s.uuid.lower() for s in client.services]
            if AF30_SERVICE in svc_uuids:
                resolved_dialect = "mxw01"

        paused = False
        events: asyncio.Queue[tuple[int, int, bytes]] = asyncio.Queue()
        magic = frame.MAGIC_MXW01 if resolved_dialect == "mxw01" else frame.MAGIC_CLASSIC

        def on_notify(_handle: Any, raw: bytearray) -> None:
            nonlocal paused
            parsed = frame.parse_lenient(bytes(raw), magic=magic)
            if parsed is None:
                return
            cmd, type_, payload = parsed
            if cmd == 0xAE:
                paused = bool(payload) and payload[0] != 0
                emit("Printer buffer full; pausing..." if paused else "Printer ready; resuming...")
            elif resolved_dialect == "mxw01" and cmd == 0xB3:
                emit(
                    "Warning: printer sent a B3 authentication challenge. "
                    "Public open-thermal-print builds do not ship vendor challenge secrets."
                )
            events.put_nowait((cmd, type_, payload))

        if notify_uuid:
            await client.start_notify(notify_uuid, on_notify)

        async def wait_for(cmd_code: int, wait_s: float) -> tuple[int, int, bytes] | None:
            loop = asyncio.get_running_loop()
            deadline = loop.time() + wait_s
            while True:
                remaining = deadline - loop.time()
                if remaining <= 0:
                    return None
                try:
                    ev = await asyncio.wait_for(events.get(), timeout=remaining)
                except asyncio.TimeoutError:
                    return None
                if ev[0] == cmd_code:
                    return ev

        async def stream(char_uuid: str, chunks: list[bytes]) -> None:
            for chunk in chunks:
                while paused:
                    await asyncio.sleep(0.02)
                await client.write_gatt_char(char_uuid, chunk, response=False)
                await asyncio.sleep(0.01)

        mtu = getattr(client, "mtu_size", 23) or 23
        chunk_size = max(20, min(240, mtu - 3))

        if resolved_dialect == "mxw01":
            await client.write_gatt_char(cmd_uuid, frame.mxw_density(density), response=False)
            await asyncio.sleep(0.1)
            await client.write_gatt_char(cmd_uuid, frame.mxw_start_print(bitmap.rows), response=False)
            ack = await wait_for(0xA9, 5.0)
            if ack is not None and ack[2] and ack[2][0] != 0:
                raise RuntimeError(f"Printer refused print job (A9 status 0x{ack[2][0]:02x})")
            await stream(data_uuid, chunk_bytes(bitmap.data, chunk_size))
            emit(f"Sent {len(bitmap.data)} bytes ({bitmap.rows} rows).")
            await client.write_gatt_char(cmd_uuid, frame.mxw_finish_print(), response=False)
            done = await wait_for(0xAA, 15.0 + bitmap.rows / 15.0)
            emit("Printer reported done." if done is not None else "Print data sent.")
        else:
            preamble, packed, postamble = build_classic_print_frames(
                bitmap, density=density, chunk_size=chunk_size
            )
            for pkt in preamble:
                await client.write_gatt_char(cmd_uuid, pkt, response=False)
                await asyncio.sleep(0.03)
            await stream(cmd_uuid, packed)
            for pkt in postamble:
                await client.write_gatt_char(cmd_uuid, pkt, response=False)
                await asyncio.sleep(0.03)
            emit(f"Sent {bitmap.rows} rows via 51 78 protocol.")


async def feed_paper(
    *,
    lines: int = 48,
    device: str | None = None,
    dialect: str = "auto",
    timeout: float = 5.0,
    log: Callable[[str], None] | None = None,
) -> None:
    """Advance thermal paper by `lines` dot rows."""
    if lines <= 0:
        return
    BleakClient, _ = _import_bleak()
    address, resolved_dialect = await resolve_printer(device, dialect=dialect, timeout=timeout)
    if resolved_dialect == "mxw01":
        # MXW01 advances paper by printing blank rows.
        await print_bitmap(Bitmap.blank(lines), device=address, dialect="mxw01", density=1, timeout=timeout, log=log)
        return

    async with BleakClient(address, timeout=20) as client:
        cmd_uuid, _, _ = pick_characteristics(client.services)
        await client.write_gatt_char(cmd_uuid, frame.cat_feed(lines), response=False)
        await asyncio.sleep(0.2)


async def query_status(
    *,
    device: str | None = None,
    dialect: str = "auto",
    timeout: float = 5.0,
) -> dict[str, Any]:
    """Query status from a connected BLE thermal printer."""
    BleakClient, _ = _import_bleak()
    address, resolved_dialect = await resolve_printer(device, dialect=dialect, timeout=timeout)
    async with BleakClient(address, timeout=20) as client:
        cmd_uuid, _, notify_uuid = pick_characteristics(client.services)
        if normalize_dialect(dialect) == "auto":
            if AF30_SERVICE in {s.uuid.lower() for s in client.services}:
                resolved_dialect = "mxw01"

        reply: asyncio.Future[bytes] = asyncio.get_running_loop().create_future()

        def on_notify(_handle: Any, raw: bytearray) -> None:
            if not reply.done():
                reply.set_result(bytes(raw))

        if notify_uuid:
            await client.start_notify(notify_uuid, on_notify)

        req = frame.mxw_status() if resolved_dialect == "mxw01" else frame.cat_status()
        await client.write_gatt_char(cmd_uuid, req, response=False)

        raw_reply: bytes | None = None
        if notify_uuid:
            try:
                raw_reply = await asyncio.wait_for(reply, timeout=3.0)
            except asyncio.TimeoutError:
                raw_reply = None

        result: dict[str, Any] = {
            "address": address,
            "dialect": resolved_dialect,
            "dialect_label": DIALECT_LABELS.get(resolved_dialect, resolved_dialect),
            "raw_reply": raw_reply.hex(" ") if raw_reply else None,
        }
        if raw_reply:
            magic = frame.MAGIC_MXW01 if resolved_dialect == "mxw01" else frame.MAGIC_CLASSIC
            parsed = frame.parse_lenient(raw_reply, magic=magic)
            if parsed is not None:
                cmd, _, payload = parsed
                result["cmd"] = f"0x{cmd:02X}"
                if resolved_dialect == "mxw01":
                    result["parsed"] = frame.parse_mxw_status(payload)
                else:
                    result["parsed"] = {"payload": payload.hex(" ")}
        return result


def main() -> None:  # pragma: no cover - legacy entrypoint delegated to otp.cli
    from .cli import main as cli_main

    cli_main()
