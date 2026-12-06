#!/usr/bin/env python3
"""project-gp100 :: read-only GPU enumeration.

Collects identity/compute/memory/system/telemetry data from documented,
read-only interfaces only (nvidia-smi, NVML via nvidia-smi XML, lspci, sysfs,
/proc). No MMIO writes, no firmware access, no driver reload.

Usage:  python3 discover_gpu.py [outfile.json]
"""
import json
import os
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from datetime import datetime, timezone

LOCAL_BIN = [os.path.expanduser("~/.local/bin"), "/usr/local/bin"]


def run(cmd, timeout=90):
    """Run a command, return (rc, stdout+stderr). Never raises."""
    env = dict(os.environ)
    env["PATH"] = ":".join(LOCAL_BIN + [env.get("PATH", "")])
    try:
        p = subprocess.run(cmd, shell=isinstance(cmd, str), capture_output=True,
                            text=True, timeout=timeout, env=env)
        return p.returncode, (p.stdout or "") + (p.stderr or "")
    except Exception as e:  # noqa: BLE001
        return 127, f"EXC: {e!r}"


def xml_to_dict(el):
    """Generic ElementTree -> dict. Attributes get '@name' keys."""
    d = {}
    for k, v in el.attrib.items():
        d["@" + k] = v
    kids = list(el)
    if not kids:
        txt = (el.text or "").strip()
        return txt if txt else d
    for c in kids:
        cval = xml_to_dict(c)
        if c.tag in d:
            if not isinstance(d[c.tag], list):
                d[c.tag] = [d[c.tag]]
            d[c.tag].append(cval)
        else:
            d[c.tag] = cval
    return d


def nvidia_smi_xml():
    rc, out = run(["nvidia-smi", "-q", "-x"], timeout=120)
    if rc != 0 or "<nvidia_smi_log" not in out:
        return {"error": out[-2000:]}
    try:
        root = ET.fromstring(out[out.index("<nvidia_smi_log"):])
        return xml_to_dict(root)
    except Exception as e:  # noqa: BLE001
        return {"error": repr(e), "raw_tail": out[-2000:]}


def nvidia_smi_query(fields):
    rc, out = run(["nvidia-smi", "--query-gpu=" + ",".join(fields),
                   "--format=csv,noheader,nounits"], timeout=60)
    if rc != 0:
        return {"error": out[-800:]}
    vals = [v.strip() for v in out.strip().splitlines()[0].split(",")]
    return dict(zip(fields, vals))


def lspci_detail(pci_id):
    rc, out = run(["lspci", "-vvvnn", "-s", pci_id], timeout=60)
    if rc != 0:
        return {"error": out[-800:]}
    parsed = {"raw": out}
    for key, pat in [
        ("kernel_driver_in_use", r"Kernel driver in use:\s*(.+)"),
        ("kernel_modules", r"Kernel modules:\s*(.+)"),
        ("lnksta", r"LnkSta:\s*(.+)"),
        ("lnkcap", r"LnkCap:\s*(.+)"),
        ("region0", r"Region 0:\s*(.+)"),
        ("region1", r"Region 1:\s*(.+)"),
        ("region3", r"Region 3:\s*(.+)"),
        ("region5", r"Region 5:\s*(.+)"),
        ("subsystem", r"Subsystem:\s*(.+)"),
        ("revision", r"^\s*Revision:\s*(.+)"),
        ("capabilities", r"Capabilities:\s*(.+)"),
    ]:
        m = re.search(pat, out, re.MULTILINE)
        if m:
            parsed[key] = m.group(1).strip()
    caps = re.findall(r"Capabilities: \[([0-9a-f]{2})\] (.+)", out)
    parsed["pcie_capabilities"] = caps
    return parsed


def sysfs_gpu(pci_id):
    base = f"/sys/bus/pci/devices/{pci_id}"
    info = {"path": base, "exists": os.path.isdir(base)}
    if not info["exists"]:
        return info

    def rd(name):
        try:
            with open(os.path.join(base, name)) as f:
                return f.read().strip()
        except Exception:  # noqa: BLE001
            return None

    info["vendor"] = rd("vendor")
    info["device"] = rd("device")
    info["subsystem_vendor"] = rd("subsystem_vendor")
    info["subsystem_device"] = rd("subsystem_device")
    info["class"] = rd("class")
    info["revision"] = rd("revision")
    info["enable"] = rd("enable")
    info["numa_node"] = rd("numa_node")
    info["current_link_speed"] = rd("current_link_speed")
    info["current_link_width"] = rd("current_link_width")
    info["max_link_speed"] = rd("max_link_speed")
    info["max_link_width"] = rd("max_link_width")
    info["local_cpulist"] = rd("local_cpulist")
    res = {}
    try:
        with open(os.path.join(base, "resource")) as f:
            for i, line in enumerate(f):
                parts = line.split()
                if len(parts) >= 2:
                    start, end = int(parts[0], 16), int(parts[1], 16)
                    size = end - start + 1 if end >= start else 0
                    res[f"bar{i}"] = {"start": hex(start), "end": hex(end),
                                      "size_bytes": size,
                                      "size_mib": round(size / 2**20, 3),
                                      "flags": parts[2] if len(parts) > 2 else None}
    except Exception:  # noqa: BLE001
        pass
    info["bars"] = res
    for drv in ("nvidia", "nouveau", "vfio-pci"):
        info[f"driver_{drv}"] = os.path.islink(os.path.join(base, "driver")) and \
            os.path.basename(os.readlink(os.path.join(base, "driver"))) == drv
    info["iommu_group"] = os.path.basename(
        os.path.realpath(os.path.join(base, "iommu_group"))) \
        if os.path.exists(os.path.join(base, "iommu_group")) else None
    return info


def main():
    out_path = sys.argv[1] if len(sys.argv) > 1 else "inventory.json"
    inv = {"generated_utc": datetime.now(timezone.utc).isoformat(),
           "host": os.uname().nodename, "kernel": os.uname().release}

    # --- identity -------------------------------------------------------
    rc, out = run(["nvidia-smi", "-L"], timeout=60)
    inv["nvidia_smi_L"] = out.strip().splitlines()

    fields = ["name", "uuid", "serial", "pci.bus_id", "pci.device_id",
              "pci.subsystem_id", "vbios_version", "driver_version",
              "memory.total", "memory.used", "compute_cap", "ecc.mode.current",
              "power.limit", "power.max_limit", "power.min_limit",
              "clocks.max.sm", "clocks.max.memory", "clocks.current.sm",
              "clocks.current.memory", "temperature.gpu", "utilization.gpu",
              "pcie.link.gen.current", "pcie.link.gen.max",
              "pcie.link.width.current", "pcie.link.width.max",
              "display_active", "display_mode", "persistence_mode"]
    inv["query"] = nvidia_smi_query(fields)
    inv["nvidia_smi_qx"] = nvidia_smi_xml()

    # --- lspci / sysfs --------------------------------------------------
    bus = None
    for line in inv["nvidia_smi_L"]:
        m = re.search(r"\(UUID:", line)
        if m:
            break
    rc, out = run("lspci -Dnn | grep -i 'vga\\|3d controller\\|nvidia' || true")
    inv["lspci_brief"] = [l for l in out.splitlines() if l.strip()]
    ids = re.findall(r"^([0-9a-f]{4,}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-9a-f])\s", out, re.M)
    inv["pci_addresses"] = ids
    inv["lspci_detail"] = {i: lspci_detail(i) for i in ids}
    inv["sysfs"] = {i: sysfs_gpu(i) for i in ids}
    if ids:
        bus = ids[0]
        for cand in ids:
            if inv["sysfs"][cand].get("class", "").startswith("0x0300") or True:
                bus = cand
                break
    inv["primary_pci"] = bus

    # --- toolchain / environment ---------------------------------------
    rc, out = run("nvcc --version")
    inv["nvcc"] = out.strip().splitlines()[-4:]
    rc, out = run("python3 -c \"import sys;print(sys.version)\"")
    inv["python"] = out.strip()
    rc, out = run("modinfo nvidia 2>/dev/null | egrep '^(version|filename|license)'")
    inv["nvidia_module"] = out.strip().splitlines()
    rc, out = run("ls /lib/firmware/nvidia/gp100 2>/dev/null")
    inv["nouveau_gp100_firmware"] = [l for l in out.splitlines() if l.strip()]
    rc, out = run("cat /proc/cmdline")
    inv["kernel_cmdline"] = out.strip()
    rc, out = run("dmesg 2>/dev/null | grep -iE 'nvidia|NVRM|Xid|nouveau' | tail -40",
                  timeout=60)
    inv["dmesg_nvidia_tail"] = out.strip().splitlines()
    rc, out = run("lspci -t")
    inv["pci_tree"] = out.strip().splitlines()

    # --- CUDA device properties via ctypes/NVML if available -----------
    with open(out_path, "w") as f:
        json.dump(inv, f, indent=2)
    print(f"wrote {out_path} ({os.path.getsize(out_path)} bytes)")


if __name__ == "__main__":
    main()
