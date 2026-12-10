"""BLE helpers: find printers and dump their GATT table. Uses bleak."""
import argparse
import asyncio

from bleak import BleakClient, BleakScanner

from . import frame

# Services known to carry the 51 78 protocol (see docs/PROTOCOL.md).
KNOWN_SERVICES = {
    f"0000{s}-0000-1000-8000-00805f9b34fb"
    for s in ("ae30", "af30", "ff00", "200a", "ae00", "ab00", "ae80")
} | {"49535343-fe7d-4ae5-8fa9-9fafd205e455"}


async def scan(timeout: float) -> None:
    found = await BleakScanner.discover(timeout=timeout, return_adv=True)
    for dev, adv in found.values():
        uuids = {u.lower() for u in adv.service_uuids}
        if uuids & KNOWN_SERVICES:
            print(f"{dev.address}  {adv.local_name or '?':<16} rssi={adv.rssi}  {sorted(uuids)}")


async def gatt(address: str) -> None:
    async with BleakClient(address, timeout=20) as client:
        for svc in client.services:
            print("service", svc.uuid)
            for ch in svc.characteristics:
                print("  ", ch.uuid, ",".join(ch.properties))


async def send(address: str, write_uuid: str, notify_uuid: str | None, hexframes: list[str]) -> None:
    async with BleakClient(address, timeout=20) as client:
        if notify_uuid:
            await client.start_notify(notify_uuid, lambda _, d: print("<-", bytes(d).hex(" ")))
        for h in hexframes:
            data = bytes.fromhex(h)
            print("->", data.hex(" "))
            await client.write_gatt_char(write_uuid, data, response=False)
            await asyncio.sleep(0.3)
        await asyncio.sleep(1.5)


def main() -> None:
    p = argparse.ArgumentParser(prog="otp")
    sub = p.add_subparsers(dest="action", required=True)
    s = sub.add_parser("scan", help="find nearby printers")
    s.add_argument("-t", "--timeout", type=float, default=10)
    g = sub.add_parser("gatt", help="dump a printer's services")
    g.add_argument("address")
    f = sub.add_parser("frame", help="build a frame: otp frame A1 3000")
    f.add_argument("code", help="command code in hex, e.g. A1")
    f.add_argument("data", nargs="?", default="")
    w = sub.add_parser("send", help="write raw hex frames and print notifications")
    w.add_argument("address")
    w.add_argument("write_uuid")
    w.add_argument("frames", nargs="+")
    w.add_argument("-n", "--notify")
    a = p.parse_args()
    if a.action == "scan":
        asyncio.run(scan(a.timeout))
    elif a.action == "gatt":
        asyncio.run(gatt(a.address))
    elif a.action == "frame":
        print(frame.build(int(a.code, 16), bytes.fromhex(a.data)).hex().upper())
    elif a.action == "send":
        asyncio.run(send(a.address, a.write_uuid, a.notify, a.frames))


if __name__ == "__main__":
    main()
