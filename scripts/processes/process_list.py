#!/usr/bin/env python3
"""Lists what is running, grouped into rows, and ends rows on request.

    process_list.py list
    process_list.py kill [--force] PID:START...
    process_list.py stop-unit user|system UNIT
    process_list.py stop-container ID

Every command prints one JSON object. START is the process start time in clock
ticks, which guards against a PID being reused between listing and killing.
"""
from __future__ import annotations

import json
import os
import re
import signal
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path

PROC = Path("/proc")
CGROUP = Path("/sys/fs/cgroup")
KTHREADD = 2
TICKS = os.sysconf("SC_CLK_TCK")

CONTAINER_RE = re.compile(r"docker[-/]([0-9a-f]{64})")
INTERPRETERS = re.compile(r"^(python[\d.]*|node|bun|deno|bash|sh|dash|zsh|fish|perl|ruby|java)$")

# Ending any of these takes the desktop session down with it.
LOCKED_NAMES = {
    "systemd", "(sd-pam)", "Hyprland", "start-hyprland", "niri", "Xwayland", "Xorg",
    "qs", "quickshell", "uwsm", "dbus-broker", "dbus-broker-launch", "dbus-daemon",
}
LOCKED_UNITS = re.compile(
    r"^(systemd-.*|dbus(-broker|-daemon)?|polkit|user@.*|wayland-(wm|session).*"
    r"|display-manager|sddm|gdm|lightdm|greetd|ly(@.*)?|plasmalogin)\.service$"
)


@dataclass
class Proc:
    pid: int
    ppid: int
    uid: int
    start: int
    comm: str
    exe: str
    args: list[str]
    cgroup: str
    mem: int = 0  # KiB

    @property
    def key(self) -> str:
        return f"{self.pid}:{self.start}"


def read_stat(pid: int) -> tuple[str, int, int, str]:
    """Returns comm, ppid, start time and state."""
    raw = (PROC / str(pid) / "stat").read_text(errors="replace")
    # comm may itself contain spaces and parentheses.
    opening, closing = raw.index("("), raw.rindex(")")
    fields = raw[closing + 2:].split()
    return raw[opening + 1:closing], int(fields[1]), int(fields[19]), fields[0]


def read_proc(pid: int) -> Proc | None:
    base = PROC / str(pid)
    try:
        comm, ppid, start, state = read_stat(pid)
        if state == "Z" or pid == KTHREADD or ppid == KTHREADD:
            return None
        uid = base.stat().st_uid
        args = [a for a in (base / "cmdline").read_text(errors="replace").split("\0") if a]
        cgroup = (base / "cgroup").read_text().strip().rpartition("::")[2]
    except (OSError, ValueError):
        return None
    try:
        exe = os.readlink(base / "exe").removesuffix(" (deleted)")
    except OSError:
        exe = ""
    return Proc(pid, ppid, uid, start, comm, exe, args, cgroup)


def read_memory(pid: int) -> int:
    """Proportional memory where permitted, otherwise resident memory."""
    for name, field in (("smaps_rollup", "Pss:"), ("status", "VmRSS:")):
        try:
            for line in (PROC / str(pid) / name).read_text(errors="replace").splitlines():
                if line.startswith(field):
                    return int(line.split()[1])
        except OSError:
            continue
    return 0


def read_all() -> dict[int, Proc]:
    procs = (read_proc(int(p.name)) for p in PROC.iterdir() if p.name.isdigit())
    return {p.pid: p for p in procs if p}


def ancestors(pid: int, procs: dict[int, Proc]) -> set[int]:
    found: set[int] = set()
    while pid in procs and pid not in found:
        found.add(pid)
        pid = procs[pid].ppid
    return found


def cgroup_memory(cgroup: str) -> int:
    """KiB used by a control group, minus reclaimable file cache, as `docker stats` counts it."""
    base = CGROUP / cgroup.lstrip("/")
    try:
        used = int((base / "memory.current").read_text())
        stat = dict(line.split() for line in (base / "memory.stat").read_text().splitlines())
        return max(0, used - int(stat.get("inactive_file", 0))) // 1024
    except (OSError, ValueError):
        return 0


def unit_of(proc: Proc) -> str:
    """The service a process belongs to, or "" for anything the user launched."""
    for part in reversed(proc.cgroup.split("/")):
        if part.endswith(".service"):
            return "" if part.startswith(("app-", "wayland-wm@", "user@")) else part
        if part.endswith((".scope", ".slice")):
            break
    return ""


def display_name(proc: Proc) -> str:
    program = os.path.basename(proc.exe) or proc.comm
    if INTERPRETERS.match(program):
        for arg in proc.args[1:]:
            if arg in ("-c", "-e"):
                break
            if not arg.startswith("-"):
                return os.path.basename(arg.rstrip("/")) or program
    return program


def group_root(proc: Proc, procs: dict[int, Proc]) -> Proc:
    """Climbs while the parent is the same program, so an app's helpers share its row."""
    while True:
        parent = procs.get(proc.ppid)
        if not parent or parent.uid != proc.uid or unit_of(parent) != unit_of(proc):
            return proc
        same = parent.exe == proc.exe if proc.exe else parent.comm == proc.comm
        if not same:
            return proc
        proc = parent


def holds_login(proc: Proc, procs: dict[int, Proc], me: int) -> bool:
    """True around the point where the login manager hands the session to the user."""
    if proc.comm == "systemctl" and any("wayland-session" in a for a in proc.args):
        return True
    parent = procs.get(proc.ppid)
    if proc.uid == me:
        return bool(parent and parent.pid != 1 and parent.uid == 0)
    return proc.uid == 0 and proc.pid != 1 and any(c.uid == me and c.ppid == proc.pid for c in procs.values())


def is_locked(members: list[Proc], unit: str, procs: dict[int, Proc], protected: set[int], me: int) -> bool:
    if unit and LOCKED_UNITS.match(unit):
        return True
    return any(
        p.pid in protected or p.comm in LOCKED_NAMES or os.path.basename(p.exe) in LOCKED_NAMES
        or holds_login(p, procs, me)
        for p in members
    )


def build_rows(procs: dict[int, Proc], me: int, protected: set[int], now_ticks: float) -> list[dict]:
    groups: dict[str, list[Proc]] = {}
    units: dict[str, str] = {}
    for proc in procs.values():
        unit = unit_of(proc)
        if unit:
            scope = "user" if "/user@" in proc.cgroup else "system"
            key = f"{scope}:{unit}"
            units[key] = unit
        else:
            key = group_root(proc, procs).key
        groups.setdefault(key, []).append(proc)

    rows = []
    for key, members in groups.items():
        unit = units.get(key, "")
        root = next((p for p in members if p.key == key), None) or min(members, key=lambda p: p.start)
        mine = key.startswith("user:") if unit else root.uid == me
        mem = sum(p.mem for p in members)
        if unit and not mine:
            # Shared memory can't be split for other users' processes, so adding them up overcounts.
            mem = cgroup_memory(root.cgroup[:root.cgroup.index(unit) + len(unit)]) or mem
        rows.append({
            "id": key,
            "kind": "system" if not mine else "service" if unit else "app",
            # Bus-activated units have generated names such as "dbus-:1.2-org.kde.kded6@0".
            "name": unit.removesuffix(".service") if unit and not unit.startswith("dbus-:") else display_name(root),
            "program": os.path.basename(root.exe) or root.comm,
            "detail": " ".join(" ".join(root.args).split())[:300] or root.comm,
            "mem": mem,
            "seconds": max(0, int((now_ticks - root.start) / TICKS)),
            "unit": unit,
            "admin": not mine,
            "locked": is_locked(members, unit, procs, protected, me),
            "processes": [
                {"id": p.key, "name": p.comm, "mem": p.mem}
                for p in sorted(members, key=lambda p: -p.mem)
            ],
        })
    return rows


def running_containers() -> list[dict]:
    try:
        result = subprocess.run(
            ["docker", "ps", "--no-trunc", "--format", "{{json .}}"],
            capture_output=True, text=True, timeout=3,
        )
        return [json.loads(line) for line in result.stdout.splitlines() if line.strip()]
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return []


def container_rows(containers: list[dict], procs: dict[int, Proc], now_ticks: float) -> list[dict]:
    members: dict[str, list[Proc]] = {}
    for proc in procs.values():
        if match := CONTAINER_RE.search(proc.cgroup):
            members.setdefault(match[1], []).append(proc)
    rows = []
    for c in containers:
        inside = sorted(members.get(c["ID"], []), key=lambda p: p.start)
        cgroup = ""
        if inside:
            path = inside[0].cgroup
            cgroup = path[:CONTAINER_RE.search(path).end()]
            if path[len(cgroup):].startswith(".scope"):
                cgroup += ".scope"
        rows.append({
            "id": f"docker:{c['ID']}",
            "kind": "docker",
            "name": c["Names"],
            "program": "docker",
            "detail": c["Image"].split("@sha256:")[0],
            "mem": cgroup_memory(cgroup) if cgroup else 0,
            "seconds": max(0, int((now_ticks - inside[0].start) / TICKS)) if inside else 0,
            "unit": "",
            "admin": False,
            "locked": False,
            "processes": [],
        })
    return rows


def memory_totals() -> tuple[int, int]:
    info = {}
    for line in (PROC / "meminfo").read_text().splitlines():
        name, value = line.split(":")
        info[name] = int(value.split()[0])
    return info["MemTotal"], info["MemTotal"] - info["MemAvailable"]


def list_command() -> dict:
    containers = running_containers()
    procs = read_all()
    now_ticks = float((PROC / "uptime").read_text().split()[0]) * TICKS
    own = os.getpid()
    # The shell runs this script, so everything above it keeps the desktop alive.
    protected = ancestors(own, procs) - {own}
    procs.pop(own, None)
    for proc in procs.values():
        proc.mem = read_memory(proc.pid)

    listed = {c["ID"] for c in containers}
    outside = {}
    for pid, proc in procs.items():
        match = CONTAINER_RE.search(proc.cgroup)
        if not (match and match[1] in listed):
            outside[pid] = proc

    total, used = memory_totals()
    rows = build_rows(outside, os.getuid(), protected, now_ticks)
    rows += container_rows(containers, procs, now_ticks)
    return {"total": total, "used": used, "rows": rows}


def alive(target: tuple[int, int]) -> bool:
    try:
        _, _, start, state = read_stat(target[0])
    except (OSError, ValueError):
        return False
    return start == target[1] and state != "Z"


def send(targets: list[tuple[int, int]], sig: signal.Signals) -> str:
    """Signals the targets, asking for admin rights only where needed. Returns an error."""
    denied = []
    for target in targets:
        if not alive(target):
            continue
        try:
            os.kill(target[0], sig)
        except ProcessLookupError:
            pass
        except PermissionError:
            denied.append(str(target[0]))
    if not denied:
        return ""
    result = subprocess.run(
        ["pkexec", "kill", f"-{sig.name.removeprefix('SIG')}", *denied], capture_output=True, text=True,
    )
    if result.returncode in (126, 127):
        return "Permission was not granted"
    return result.stderr.strip() if result.returncode else ""


def wait_gone(targets: list[tuple[int, int]], seconds: float) -> list[tuple[int, int]]:
    deadline = time.monotonic() + seconds
    left = [t for t in targets if alive(t)]
    while left and time.monotonic() < deadline:
        time.sleep(0.05)
        left = [t for t in left if alive(t)]
    return left


def kill_command(targets: list[tuple[int, int]], force: bool) -> dict:
    if force:
        error = send(targets, signal.SIGKILL)
        left = wait_gone(targets, 1)
    else:
        # Ask the app's main process first so it can save and close its own helpers.
        pids = {pid for pid, _ in targets}
        mains = []
        for target in targets:
            try:
                if read_stat(target[0])[1] not in pids:
                    mains.append(target)
            except (OSError, ValueError):
                continue
        error = send(mains, signal.SIGTERM)
        left = targets if error else wait_gone(targets, 1.5)
        if left and not error:
            error = send([t for t in left if t not in mains], signal.SIGTERM)
            left = wait_gone(left, 1.5)
    return {"ok": not left, "canForce": bool(left) and not error, "error": error}


def run_command(command: list[str]) -> dict:
    try:
        result = subprocess.run(command, capture_output=True, text=True, timeout=90)
    except (OSError, subprocess.TimeoutExpired) as error:
        return {"ok": False, "canForce": False, "error": str(error)}
    ok = result.returncode == 0
    return {"ok": ok, "canForce": False, "error": "" if ok else result.stderr.strip()}


def parse_target(text: str) -> tuple[int, int]:
    pid, start = text.split(":")
    target = int(pid), int(start)
    if target[0] <= 1:
        raise ValueError(f"refusing to signal PID {target[0]}")
    return target


def main(argv: list[str]) -> int:
    match argv:
        case ["list"]:
            result = list_command()
        case ["kill", "--force", *targets] if targets:
            result = kill_command([parse_target(t) for t in targets], force=True)
        case ["kill", *targets] if targets:
            result = kill_command([parse_target(t) for t in targets], force=False)
        case ["stop-unit", ("user" | "system") as scope, unit]:
            result = run_command(["systemctl", f"--{scope}", "stop", "--", unit])
        case ["stop-container", container]:
            result = run_command(["docker", "stop", "--", container])
        case _:
            print(__doc__, file=sys.stderr)
            return 2
    print(json.dumps(result))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
