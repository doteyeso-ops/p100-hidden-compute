#!/usr/bin/env python3
"""project-gp100 :: NVML read-only capability probe (no writes).

Uses ctypes against libnvidia-ml.so.1 and prints every capability field NVML
will disclose for the device, including the driver-reported core count
(nvmlDeviceGetNumGpuCores) which is the vendor API's own statement about how
much compute hardware the product configuration exposes.

Usage: python3 nvml_probe.py [json-out]
"""
import ctypes as C
import json
import sys


def load():
    for name in ("libnvidia-ml.so.1", "libnvidia-ml.so"):
        try:
            return C.CDLL(name)
        except OSError:
            continue
    raise SystemExit("NVML library not found")


class PciInfo(C.Structure):
    _fields_ = [("busIdLegacy", C.c_char * 16), ("domain", C.c_uint),
                ("bus", C.c_uint), ("device", C.c_uint), ("pciDeviceId", C.c_uint),
                ("pciSubSystemId", C.c_uint), ("busId", C.c_char * 32)]


class Memory(C.Structure):
    _fields_ = [("total", C.c_ulonglong), ("free", C.c_ulonglong),
                ("used", C.c_ulonglong)]


class Utilization(C.Structure):
    _fields_ = [("gpu", C.c_uint), ("memory", C.c_uint)]


class EccMode(C.Structure):
    _fields_ = [("current", C.c_int), ("pending", C.c_int)]


class ClockInfo(C.Structure):
    _fields_ = [("graphics", C.c_uint), ("sm", C.c_uint), ("mem", C.c_uint),
                ("video", C.c_uint)]


def main():
    out_path = sys.argv[1] if len(sys.argv) > 1 else "nvml_probe.json"
    nvml = load()

    def call(fn, *args, ctype=C.c_uint, default=None):
        f = getattr(nvml, fn, None)
        if f is None:
            return {"error": "symbol absent from this NVML"}
        try:
            r = f(*args)
        except Exception as e:  # noqa: BLE001
            return {"error": repr(e)}
        if r != 0:
            return {"error": f"ret={r}"}
        return args[-1].value if args and isinstance(args[-1], C.c_uint) and default is None \
            else (args[-1].value if hasattr(args[-1], "value") else True)

    if nvml.nvmlInit_v2() != 0:
        raise SystemExit("nvmlInit failed")

    def s(fn, *a):
        f = getattr(nvml, fn, None)
        if f is None:
            return "ABSENT"
        try:
            r = f(*a)
            return r
        except Exception as e:  # noqa: BLE001
            return f"EXC {e!r}"

    count = C.c_uint()
    nvml.nvmlDeviceGetCount_v2(C.byref(count))
    res = {"nvml_version": s("nvmlSystemGetNVMLVersion"), "device_count": count.value,
           "driver_version": (lambda b: (s("nvmlSystemGetDriverVersion", b), b.value.decode())[1])(
               C.create_string_buffer(80)),
           "devices": []}

    for i in range(count.value):
        h = C.c_void_p()
        if nvml.nvmlDeviceGetHandleByIndex_v2(i, C.byref(h)) != 0:
            continue
        d = {"index": i}

        def getstr(fn, size=96, *extra):
            if not hasattr(nvml, fn):
                return "ABSENT"
            b = C.create_string_buffer(size)
            r = getattr(nvml, fn)(h, *extra, b) if extra else getattr(nvml, fn)(h, b)
            return b.value.decode(errors="replace") if r == 0 else f"ret={r}"

        d["name"] = getstr("nvmlDeviceGetName", 96)
        d["vbios"] = getstr("nvmlDeviceGetVbiosVersion", 64)
        d["serial"] = getstr("nvmlDeviceGetSerial", 64)
        d["board_part_number"] = getstr("nvmlDeviceGetBoardPartNumber", 64)
        d["uuid"] = getstr("nvmlDeviceGetUUID", 96)

        pi = PciInfo()
        d["pci"] = ({"busId": pi.busId.decode(errors="replace"),
                     "deviceId": hex(pi.pciDeviceId), "subSystemId": hex(pi.pciSubSystemId)}
                    if nvml.nvmlDeviceGetPciInfo_v3(h, C.byref(pi)) == 0 or
                    nvml.nvmlDeviceGetPciInfo_v2(h, C.byref(pi)) == 0 else {"error": True})

        # ---- THE key vendor statement about exposed compute hardware ----
        core = C.c_uint()
        if hasattr(nvml, "nvmlDeviceGetNumGpuCores"):
            r = nvml.nvmlDeviceGetNumGpuCores(h, C.byref(core))
            d["num_gpu_cores"] = core.value if r == 0 else f"ret={r}"
        else:
            d["num_gpu_cores"] = "ABSENT"

        cc = C.c_int()
        d["compute_capability"] = (f"{cc.value}" if nvml.nvmlDeviceGetCudaComputeCapability(h, C.byref(cc)) == 0 else "err")

        m = Memory()
        if nvml.nvmlDeviceGetMemoryInfo(h, C.byref(m)) == 0:
            d["memory"] = {"total_mib": m.total // 2**20, "used_mib": m.used // 2**20,
                           "free_mib": m.free // 2**20}

        u = Utilization()
        if nvml.nvmlDeviceGetUtilizationRates(h, C.byref(u)) == 0:
            d["utilization"] = {"gpu_pct": u.gpu, "mem_pct": u.memory}

        ci = ClockInfo()
        if nvml.nvmlDeviceGetClockInfo(h, 0, C.byref(ci)) == 0:
            d["clocks_mhz"] = {"sm": ci.sm, "mem": ci.mem}

        tmp = C.c_uint()
        if nvml.nvmlDeviceGetTemperature(h, 0, C.byref(tmp)) == 0:
            d["temp_c"] = tmp.value

        pw = C.c_uint()
        if nvml.nvmlDeviceGetPowerUsage(h, C.byref(pw)) == 0:
            d["power_mw"] = pw.value
        lim = C.c_uint()
        if nvml.nvmlDeviceGetPowerManagementLimit(h, C.byref(lim)) == 0:
            d["power_limit_mw"] = lim.value
        rng = (C.c_uint * 2)()
        if nvml.nvmlDeviceGetPowerManagementLimitConstraints(h, rng) == 0:
            d["power_limit_range_mw"] = [rng[0], rng[1]]
        dflt = C.c_uint()
        if nvml.nvmlDeviceGetPowerManagementDefaultLimit(h, C.byref(dflt)) == 0:
            d["power_limit_default_mw"] = dflt.value
        enf = C.c_uint()
        if nvml.nvmlDeviceGetEnforcedPowerLimit(h, C.byref(enf)) == 0:
            d["power_limit_enforced_mw"] = enf.value

        em = EccMode()
        if nvml.nvmlDeviceGetEccMode(h, C.byref(em), C.byref(em)) == 0:
            d["ecc"] = {"current": em.current, "pending": em.pending}

        gen, wid = C.c_uint(), C.c_uint()
        if nvml.nvmlDeviceGetCurrPcieLinkGeneration(h, C.byref(gen)) == 0:
            d["pcie_gen_current"] = gen.value
        if nvml.nvmlDeviceGetMaxPcieLinkGeneration(h, C.byref(gen)) == 0:
            d["pcie_gen_max"] = gen.value
        if nvml.nvmlDeviceGetCurrPcieLinkWidth(h, C.byref(wid)) == 0:
            d["pcie_width_current"] = wid.value
        if nvml.nvmlDeviceGetMaxPcieLinkWidth(h, C.byref(wid)) == 0:
            d["pcie_width_max"] = wid.value

        ps = C.c_int()
        if nvml.nvmlDeviceGetPerformanceState(h, C.byref(ps)) == 0:
            d["perf_state"] = f"P{ps.value}"

        thr = C.c_ulonglong()
        if nvml.nvmlDeviceGetCurrentClocksThrottleReasons(h, C.byref(thr)) == 0:
            bits = {0x1: "GpuIdle", 0x2: "ApplicationsClocksSetting", 0x4: "SwPowerCap",
                    0x8: "HwSlowdown", 0x10: "SyncBoost", 0x20: "SwThermalSlowdown",
                    0x40: "HwThermalSlowdown", 0x80: "HwPowerBrakeSlowdown",
                    0x100: "DisplayClockSetting"}
            d["throttle_reasons"] = [v for k, v in bits.items() if thr.value & k] or ["None"]

        if nvml.nvmlDeviceGetMemoryInfo(h, C.byref(m)) == 0:
            pass

        # VBIOS / InfoROM identity
        ver = C.c_uint()
        d["inforom_version"] = {}
        for part in (0, 1, 2, 3):
            if nvml.nvmlDeviceGetInforomVersion(h, part, C.byref(ver)) == 0:
                d["inforom_version"][part] = ver.value
        img = C.c_uint()
        obj = C.c_uint()
        if nvml.nvmlDeviceGetInforomImageVersion(h, img, C.byref(img)) == 0:
            pass

        # GSP / vGPU / MIG presence (should be absent on Pascal)
        d["mig_supported"] = ("ABSENT" if not hasattr(nvml, "nvmlDeviceGetMigMode") else "present-symbol")

        res["devices"].append(d)

    nvml.nvmlShutdown()
    with open(out_path, "w") as f:
        json.dump(res, f, indent=2)
    print(json.dumps(res, indent=2))


if __name__ == "__main__":
    main()
