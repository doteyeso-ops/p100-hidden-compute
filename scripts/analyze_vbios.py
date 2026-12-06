#!/usr/bin/env python3
"""project-gp100 :: Pascal VBIOS structural analysis (offline, read-only).

Parses the dumped Tesla P100 PCIe VBIOS images:
  - PROM header (signature, version string, device/vendor IDs)
  - 'BIT' (BIOS Initialisation Table) blocks + DevInit opcode census
  - 'NPDE/NPDS' pointer tables, DCB, GPIO/I2C table presence
  - ASCII strings of interest
  - byte-level diff between the as-shipped ROM and the same card after
    `nvflash --gpumode graphics` (a vendor-supported, non-volatile change)

The point is to establish *what the ROM actually contains* with respect to
compute-resource configuration, rather than assuming.
"""
import json
import sys
import struct
from pathlib import Path

BASE = Path(r"C:\Users\Laptop\Desktop\T3600-P100-diagnostics\card-side-research\actual-card-backup")
ROM_ORIG = BASE / "p100-original-read1.rom"
ROM_GFX = BASE / "p100-graphics-mode-readback.rom"


def rom_base(b):
    """nvflash dumps wrap the image in an 'NVGI' container; the ROM proper
    starts 0x18 bytes before the 'Version xx.xx.xx.xx.xx' string."""
    i = b.find(b"Version ")
    return max(0, i - 0x18) if i > 0 else 0


def parse_header(b):
    base = rom_base(b)
    b = b[base:]
    h = {}
    h["container"] = "NVGI-wrapped nvflash dump" if base else "raw ROM"
    h["rom_base_offset"] = hex(base)
    h["size"] = len(b)
    h["signature"] = b[0:2].hex()
    # NVIDIA PROM header: 0x06 = device id, 0x08 = vendor id (u16 LE each)
    h["dev_id_at_0x06"] = f"{struct.unpack_from('<H', b, 6)[0]:04x}"
    h["ven_id_at_0x08"] = f"{struct.unpack_from('<H', b, 8)[0]:04x}"
    h["version_str"] = b[0x18:0x30].split(b"\0")[0].decode("latin-1")
    h["copyright"] = b[0x30:0x70].split(b"\0")[0].decode("latin-1", "replace")
    # NPDE pointer (NVIDIA Pointer Data Entry) is a 4-byte offset at 0x70 in
    # most Pascal ROMs; report it but verify the target looks sane.
    npde = struct.unpack_from("<I", b, 0x70)[0]
    h["npde_ptr"] = hex(npde)
    if 0 < npde < len(b) - 4 and b[npde:npde + 4] in (b"NPDE", b"NPDS"):
        h["npde_magic"] = b[npde:npde + 4].decode()
    return h


def find_bit(b):
    """Locate BIT tables in the ROM proper (past any nvflash container)."""
    base = rom_base(b)
    b = b[base:]
    out = []
    i = 0
    while True:
        i = b.find(b"BIT", i)
        if i < 0:
            break
        out.append({"rom_offset": hex(i), "file_offset": hex(i + base),
                    "header": b[i:i + 12].hex()})
        i += 3
    return out


def devinit_opcodes(b, bit_off, limit=8000):
    """Very rough census of DevInit script bytes: opcode = byte & 0x3f."""
    start = int(bit_off, 16) + 4
    seg = b[start:start + limit]
    census = {}
    for byte in seg:
        op = byte & 0x3F
        census[op] = census.get(op, 0) + 1
    return dict(sorted(census.items(), key=lambda kv: -kv[1])[:12])


def strings(b, minlen=6):
    out, cur = [], bytearray()
    for byte in b:
        if 32 <= byte < 127:
            cur.append(byte)
        else:
            if len(cur) >= minlen:
                out.append(cur.decode("latin-1"))
            cur = bytearray()
    if len(cur) >= minlen:
        out.append(cur.decode("latin-1"))
    return out


def diff(a, b):
    if len(a) != len(b):
        return {"length_mismatch": [len(a), len(b)]}
    runs, i, n = [], 0, len(a)
    while i < n:
        if a[i] != b[i]:
            j = i
            while j < n and a[j] != b[j]:
                j += 1
            runs.append({"offset": hex(i), "len": j - i,
                         "orig": a[i:j].hex(), "gfx": b[i:j].hex()})
            i = j
        else:
            i += 1
    return {"differing_bytes": sum(r["len"] for r in runs), "runs": runs[:60],
            "run_count": len(runs)}


def main():
    a = ROM_ORIG.read_bytes()
    res = {"orig": parse_header(a)}
    bits = find_bit(a)
    res["orig"]["bit_tables"] = bits
    if bits:
        res["orig"]["devinit_opcode_census_bit0"] = devinit_opcodes(a, bits[0]["rom_offset"])
    s = strings(a)
    res["orig"]["string_count"] = len(s)
    res["orig"]["notable_strings"] = [x for x in s if any(k in x.upper() for k in
        ("P100", "GP100", "VERSION", "BIT", "NPDS", "DEVINIT", "COMPUTE", "ECC"))][:40]

    if ROM_GFX.exists():
        g = ROM_GFX.read_bytes()
        res["gfx"] = parse_header(g)
        res["gfx"]["bit_tables"] = find_bit(g)
        res["diff_orig_vs_graphics_mode"] = diff(a, g)
    print(json.dumps(res, indent=2)[:6000])
    Path("hardware/vbios_analysis.json").write_text(json.dumps(res, indent=2))
    print("\nwrote hardware/vbios_analysis.json")


if __name__ == "__main__":
    main()
