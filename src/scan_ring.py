#!/usr/bin/env python3
"""Scan for nearby SR116 / LoraFit smart rings and dump their complete GATT tree.

Usage:
    python src/scan_ring.py                         # Scan 8s and highlight matching rings
    python src/scan_ring.py --timeout 12            # Custom scan duration
    python src/scan_ring.py --connect <ADDR|NAME>   # Connect & dump GATT to work/gatt_dump.json
    python src/scan_ring.py --auto                  # Auto-connect to strongest matched ring
"""

from __future__ import annotations

import argparse
import asyncio
import json
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

from bleak import BleakClient, BleakScanner
from bleak.backends.device import BLEDevice
from bleak.backends.scanner import AdvertisementData

# Support running as `python src/scan_ring.py` or `python -m src.scan_ring`
ROOT_DIR = Path(__file__).resolve().parent.parent
if str(ROOT_DIR) not in sys.path:
    sys.path.insert(0, str(ROOT_DIR))

from src.protocol import (  # noqa: E402
    HID_SERVICE_FRAG,
    JT_MANUFACTURER_ID,
    JT_SERVICE_FRAG,
    JY_MANUFACTURER_ID,
    JY_SERVICE_FRAG,
    SAFE_READ_DIS_FRAGS,
    is_jietuo_manufacturer_data,
    parse_jy_broadcast_info,
)

NAME_HINTS = ("sr116", "lorafit", "ring", "r0", "jy")


def classify_advertisement(
    device: BLEDevice, adv: AdvertisementData
) -> Tuple[bool, List[str], Dict[str, Any]]:
    """Evaluate whether a BLE advertisement matches LoraFit / SR116 fingerprints."""
    reasons: List[str] = []
    extra: Dict[str, Any] = {}

    name = (device.name or adv.local_name or "").strip()
    lower_name = name.lower()
    if any(hint in lower_name for hint in NAME_HINTS):
        reasons.append(f"name_hint({name})")

    # Check Manufacturer Specific Data (rf0.java:545-570, 617-623)
    mfr_hex: Dict[str, str] = {}
    for mfr_id, data in (adv.manufacturer_data or {}).items():
        mfr_hex[f"0x{mfr_id:04X}"] = data.hex().upper()
        if mfr_id == JY_MANUFACTURER_ID:
            reasons.append("mfr_JIANYUN(0x594A)")
            binfo = parse_jy_broadcast_info(data)
            if binfo is not None:
                extra["jy_broadcast"] = {
                    "product_type": binfo.product_type,
                    "is_support_hid": binfo.is_support_hid,
                    "is_support_classic_bt": binfo.is_support_classic_bt,
                }
        elif is_jietuo_manufacturer_data(mfr_id, data):
            reasons.append("mfr_JIETUO(0x05D6+6800)")
        elif mfr_id == JT_MANUFACTURER_ID:
            reasons.append("mfr_0x05D6")
    if mfr_hex:
        extra["manufacturer_data"] = mfr_hex

    # Check advertised service UUIDs
    svc_uuids = [u.lower() for u in (adv.service_uuids or [])]
    for u in svc_uuids:
        if JY_SERVICE_FRAG in u:
            reasons.append("adv_uuid_56FF(JIANYUN)")
        if JT_SERVICE_FRAG in u:
            reasons.append("adv_uuid_6800(JIETUO)")
        if HID_SERVICE_FRAG in u:
            extra["has_adv_hid_1812"] = True

    is_strong_match = any(
        r.startswith(("mfr_JIANYUN", "mfr_JIETUO", "adv_uuid_56FF", "adv_uuid_6800"))
        for r in reasons
    ) or ("sr116" in lower_name or "lorafit" in lower_name)

    return is_strong_match, reasons, extra


async def scan_devices(timeout: float = 8.0) -> List[Dict[str, Any]]:
    print(f"[*] Scanning BLE devices for {timeout:.1f}s ...")
    discovered = await BleakScanner.discover(timeout=timeout, return_adv=True)

    rows: List[Dict[str, Any]] = []
    for _addr, (dev, adv) in discovered.items():
        strong, reasons, extra = classify_advertisement(dev, adv)
        rows.append(
            {
                "address": dev.address,
                "name": dev.name or adv.local_name or "(unnamed)",
                "rssi": adv.rssi,
                "service_uuids": list(adv.service_uuids or []),
                "strong_match": strong,
                "match_reasons": reasons,
                "extra": extra,
                "ble_device": dev,
            }
        )

    rows.sort(
        key=lambda r: (
            0 if r["strong_match"] else (1 if r["match_reasons"] else 2),
            -(r["rssi"] if r["rssi"] is not None else -999),
        )
    )
    return rows


def print_scan_table(rows: List[Dict[str, Any]], show_all: bool = False) -> None:
    if not rows:
        print("[!] No BLE devices discovered. Check Bluetooth permissions / power.")
        return

    print("\n=== Discovered BLE Devices ===")
    shown = 0
    for idx, r in enumerate(rows, 1):
        if not show_all and not r["match_reasons"] and r["name"] == "(unnamed)":
            continue
        tag = "[MATCH]" if r["strong_match"] else ("[HINT] " if r["match_reasons"] else "       ")
        reasons_str = ", ".join(r["match_reasons"]) if r["match_reasons"] else "-"
        print(
            f"{tag} #{idx:02d}  RSSI={str(r['rssi']):>4s} dBm  "
            f"Name={r['name']!r:<22s}  Addr={r['address']}  Reasons={reasons_str}"
        )
        if r["strong_match"] or r["match_reasons"]:
            if r["service_uuids"]:
                print(f"          Adv Services: {r['service_uuids']}")
            if r["extra"]:
                print(f"          Metadata    : {json.dumps(r['extra'], ensure_ascii=False)}")
        shown += 1

    print(f"\n[*] Total discovered: {len(rows)} (displayed: {shown}; use --all to show unnamed devices)")


async def resolve_target_device(target: Optional[str], timeout: float) -> Optional[BLEDevice]:
    rows = await scan_devices(timeout=timeout)
    print_scan_table(rows, show_all=False)

    if target is None:
        candidates = [r for r in rows if r["strong_match"]]
        if not candidates:
            print("[!] No strong SR116/LoraFit match found for --auto.")
            return None
        chosen = candidates[0]
        print(f"\n[*] Auto-selected strongest match: {chosen['name']} ({chosen['address']})")
        return chosen["ble_device"]

    target_lower = target.strip().lower()
    for r in rows:
        if r["address"].lower() == target_lower or target_lower in r["name"].lower():
            print(f"\n[*] Matched target: {r['name']} ({r['address']})")
            return r["ble_device"]

    print(f"[!] Target {target!r} not found during scan.")
    return None


async def dump_gatt_tree(device: BLEDevice, out_path: Path) -> Dict[str, Any]:
    print(f"[*] Connecting to {device.name or '(unnamed)'} ({device.address}) ...")
    async with BleakClient(device, timeout=20.0) as client:
        mtu = getattr(client, "mtu_size", None)
        print(f"[+] Connected! Negotiated MTU: {mtu}")

        detected_type = "UNKNOWN"
        services_dump: List[Dict[str, Any]] = []

        print("\n=== GATT Service Tree ===")
        for svc in client.services:
            svc_uuid = str(svc.uuid)
            svc_lower = svc_uuid.lower()
            if JY_SERVICE_FRAG in svc_lower:
                detected_type = "TYPE_1_JIANYUN (56FF)"
            elif JT_SERVICE_FRAG in svc_lower and detected_type == "UNKNOWN":
                detected_type = "TYPE_2_JIETUO (6800)"

            print(f"\nService {svc_uuid} (handle=0x{svc.handle:04X}) [{svc.description}]")
            svc_entry: Dict[str, Any] = {
                "uuid": svc_uuid,
                "handle": svc.handle,
                "description": svc.description,
                "characteristics": [],
            }

            for char in svc.characteristics:
                char_uuid = str(char.uuid)
                props = list(char.properties)
                print(
                    f"  ├── Char {char_uuid} (handle=0x{char.handle:04X}) "
                    f"props={props} [{char.description}]"
                )
                char_entry: Dict[str, Any] = {
                    "uuid": char_uuid,
                    "handle": char.handle,
                    "description": char.description,
                    "properties": props,
                    "descriptors": [],
                }

                # Safely read standard read-only Device Info / Battery values
                if "read" in props and any(frag in char_uuid.lower() for frag in SAFE_READ_DIS_FRAGS):
                    try:
                        val = bytes(await client.read_gatt_char(char))
                        char_entry["value_hex"] = val.hex().upper()
                        if "2a19" in char_uuid.lower() and len(val) >= 1:
                            char_entry["value_decoded"] = f"{val[0]}%"
                        else:
                            try:
                                char_entry["value_decoded"] = val.decode("utf-8").strip("\x00")
                            except UnicodeDecodeError:
                                pass
                        print(
                            f"  │     Read Value: {char_entry['value_hex']} "
                            f"({char_entry.get('value_decoded', '')})"
                        )
                    except Exception as exc:
                        char_entry["read_error"] = str(exc)

                for desc in char.descriptors:
                    desc_uuid = str(desc.uuid)
                    print(f"  │     └── Desc {desc_uuid} (handle=0x{desc.handle:04X}) [{desc.description}]")
                    char_entry["descriptors"].append(
                        {
                            "uuid": desc_uuid,
                            "handle": desc.handle,
                            "description": desc.description,
                        }
                    )

                svc_entry["characteristics"].append(char_entry)
            services_dump.append(svc_entry)

        dump_obj = {
            "dumped_at": datetime.now(timezone.utc).isoformat(),
            "device_name": device.name,
            "device_address": device.address,
            "mtu_size": mtu,
            "detected_protocol": detected_type,
            "services": services_dump,
        }

        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(json.dumps(dump_obj, indent=2, ensure_ascii=False), encoding="utf-8")
        print(f"\n[+] Detected protocol profile: {detected_type}")
        print(f"[+] GATT dump saved to: {out_path}")
        return dump_obj


def parse_args() -> argparse.Namespace:
    p = argparse.ArgumentParser(description="Scan SR116 / LoraFit BLE rings and dump GATT tree.")
    p.add_argument("--timeout", type=float, default=8.0, help="BLE scan duration in seconds (default: 8)")
    p.add_argument("--all", action="store_true", help="Include unnamed BLE devices in scan output")
    p.add_argument("--connect", type=str, default=None, help="Device address/UUID or name substring to connect & dump GATT")
    p.add_argument("--auto", action="store_true", help="Auto-connect to the strongest matched ring and dump GATT")
    p.add_argument(
        "--out",
        type=Path,
        default=ROOT_DIR / "work" / "gatt_dump.json",
        help="Path to save GATT JSON dump (default: work/gatt_dump.json)",
    )
    return p.parse_args()


async def main_async() -> int:
    args = parse_args()
    if args.connect or args.auto:
        dev = await resolve_target_device(args.connect if args.connect else None, timeout=args.timeout)
        if dev is None:
            return 1
        await dump_gatt_tree(dev, args.out)
        return 0

    rows = await scan_devices(timeout=args.timeout)
    print_scan_table(rows, show_all=args.all)
    return 0


def main() -> None:
    try:
        raise SystemExit(asyncio.run(main_async()))
    except KeyboardInterrupt:
        print("\n[!] Interrupted by user.")
        raise SystemExit(130)


if __name__ == "__main__":
    main()
