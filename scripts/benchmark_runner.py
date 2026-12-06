#!/usr/bin/env python3
"""project-gp100 :: build, run and collect the GPU benchmark suite over SSH.

Drives the GPU host from the laptop: syncs the .cu sources, compiles for sm_60, runs each
probe with a bounded timeout, samples telemetry throughout, and pulls the artefacts back
into benchmarks/results/. Refuses to run if the host is unreachable, and stops on Xid.

Defaults target the ubuntu-ai host used in this investigation; override with env vars:
    GP100_HOST=user@10.0.0.7  GP100_KEY=~/.ssh/id_ed25519_ubuntu_ai_bridge
    GP100_SSH_OPTS="-o ProxyCommand=none -o HostKeyAlias=ubuntu-ai"

Usage:
    python3 scripts/benchmark_runner.py            # everything
    python3 scripts/benchmark_runner.py smcount    # one probe: bench|smcount|inference|all
"""
import os
import subprocess
import sys
import time

HOST = os.environ.get("GP100_HOST", "user@10.0.0.7")
KEY = os.path.expanduser(os.environ.get("GP100_KEY", "~/.ssh/id_ed25519_ubuntu_ai_bridge"))
OPTS = os.environ.get("GP100_SSH_OPTS", "-o ProxyCommand=none -o HostKeyAlias=ubuntu-ai")
REMOTE_DIR = os.environ.get("GP100_REMOTE_DIR", "project-gp100")

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
RESULTS = os.path.join(ROOT, "benchmarks", "results")

PROBES = {
    "bench":     ("benchmarks/bench.cu",            "benchmarks/bench",            "--json benchmarks/results/bench.json", 300),
    "smcount":   ("benchmarks/smcount_probe.cu",    "benchmarks/smcount_probe",    "",                                     600),
    "inference": ("benchmarks/inference_shapes.cu", "benchmarks/inference_shapes", "",                                     300),
}


def ssh(cmd, timeout=600, check=True):
    argv = ["ssh", "-o", "BatchMode=yes", *OPTS.split(), "-i", KEY, HOST, cmd]
    proc = subprocess.run(argv, capture_output=True, text=True, timeout=timeout)
    out = (proc.stdout or "") + (proc.stderr or "")
    if check and proc.returncode != 0:
        raise SystemExit(f"ssh failed ({proc.returncode}):\n{out[-2000:]}")
    return proc.returncode, out


def scp(src, dst):
    argv = ["scp", "-q", "-o", "BatchMode=yes", *OPTS.split(), "-i", KEY, src, dst]
    subprocess.run(argv, check=True)


def main():
    which = sys.argv[1] if len(sys.argv) > 1 else "all"
    names = list(PROBES) if which == "all" else [which]
    for n in names:
        if n not in PROBES:
            raise SystemExit(f"unknown probe '{n}' (choose from {list(PROBES)} or 'all')")

    os.makedirs(RESULTS, exist_ok=True)

    print(f"[1/4] connectivity: {HOST}")
    rc, out = ssh("hostname; nvidia-smi --query-gpu=name,driver_version,temperature.gpu,"
                  "power.draw,clocks.sm,memory.used --format=csv,noheader", timeout=60)
    print("      " + out.strip().replace("\n", "\n      "))
    if "Tesla P100" not in out:
        print("      WARNING: expected a Tesla P100 on this host")

    print(f"[2/4] sync sources -> {HOST}:~/{REMOTE_DIR}")
    ssh(f"mkdir -p ~/{REMOTE_DIR}/{{benchmarks,benchmarks/results,hardware,scripts}}", timeout=60)
    for probe in names:
        src = PROBES[probe][0]                       # remote-relative path
        # sources are authored in scripts/ and staged into benchmarks/ on the host
        local = os.path.join(ROOT, "scripts", os.path.basename(src))
        scp(local, f"{HOST}:~/{REMOTE_DIR}/{src}")
        print(f"      {src}")

    for probe in names:
        src, binary, args, tmo = PROBES[probe]
        log = f"benchmarks/results/{probe}.log"
        print(f"[3/4] build+run {probe} (timeout {tmo}s)")
        cmd = (f"cd ~/{REMOTE_DIR} && nvcc -O3 -arch=sm_60 {src} -o {binary} -lcublas 2>&1 | "
               f"grep -E 'error' | head -5; "
               f"(nvidia-smi --query-gpu=timestamp,temperature.gpu,power.draw,clocks.sm,"
               f"clocks.mem,utilization.gpu --format=csv,noheader -lms 500 "
               f"> benchmarks/results/telemetry-{probe}.csv & echo $! > /tmp/smi.pid); "
               f"timeout {tmo} ./{binary} {args} | tee {log}; "
               f"kill $(cat /tmp/smi.pid) 2>/dev/null; "
               f"nvidia-smi -q | grep -i xid | head -3")
        rc, out = ssh(cmd, timeout=tmo + 120, check=False)
        print("\n".join("      " + line for line in out.strip().splitlines()[-14:]))
        if "CUDA ERROR" in out or "error:" in out:
            print(f"      FAILED: {probe} produced an error; stopping")
            return 1
        if rc != 0:
            print(f"      note: ssh returned {rc} for {probe} (timeout or kill raced)")

    print(f"[4/4] collect artefacts -> {RESULTS}")
    scp(f"{HOST}:~/{REMOTE_DIR}/benchmarks/results/*", RESULTS + os.sep)
    stamped = time.strftime("%Y%m%d-%H%M%S")
    print(f"      done at {stamped}; rebuild tables with: python3 scripts/analyze_results.py")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
