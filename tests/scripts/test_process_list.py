from __future__ import annotations

import importlib.util
import json
import subprocess
import sys
import time
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "processes" / "process_list.py"
spec = importlib.util.spec_from_file_location("process_list", SCRIPT)
process_list = importlib.util.module_from_spec(spec)
sys.modules["process_list"] = process_list
spec.loader.exec_module(process_list)

ME = 1000
SESSION = "/user.slice/user-1000.slice/user@1000.service/session.slice/wayland-wm@hyprland.desktop.service"
USER_UNIT = "/user.slice/user-1000.slice/user@1000.service/session.slice/"


def proc(pid, ppid, comm, exe="", uid=ME, mem=100, args=None, cgroup=SESSION):
    return process_list.Proc(pid, ppid, uid, pid * 10, comm, exe, args or [exe or comm], cgroup, mem)


def rows(*items, protected=()):
    table = {p.pid: p for p in items}
    return {r["name"]: r for r in process_list.build_rows(table, ME, set(protected), 1e6)}


class GroupingTests(unittest.TestCase):
    def test_same_program_children_share_a_row(self):
        result = rows(
            proc(10, 1, "zen-bin", "/opt/zen-bin", mem=500),
            proc(11, 10, "forkserver", "/opt/zen-bin", mem=10),
            proc(12, 11, "Isolated Web Co", "/opt/zen-bin", mem=300),
        )
        self.assertEqual(list(result), ["zen-bin"])
        self.assertEqual(result["zen-bin"]["mem"], 810)
        self.assertEqual(len(result["zen-bin"]["processes"]), 3)

    def test_program_started_in_a_terminal_gets_its_own_row(self):
        result = rows(
            proc(10, 1, "kitty", "/usr/bin/kitty"),
            proc(11, 10, "fish", "/usr/bin/fish"),
            proc(12, 11, "node", "/usr/bin/node", args=["node", "/srv/app/server.js"]),
        )
        self.assertEqual(set(result), {"kitty", "fish", "server.js"})

    def test_services_are_grouped_by_unit(self):
        result = rows(
            proc(10, 1, "pipewire", "/usr/bin/pipewire", cgroup=USER_UNIT + "pipewire.service"),
            proc(20, 1, "nginx", uid=0, cgroup="/system.slice/nginx.service"),
            proc(21, 20, "nginx", uid=33, cgroup="/system.slice/nginx.service/workers"),
        )
        self.assertEqual(result["pipewire"]["kind"], "service")
        self.assertFalse(result["pipewire"]["admin"])
        self.assertEqual(result["nginx"]["kind"], "system")
        self.assertTrue(result["nginx"]["admin"])
        self.assertEqual(len(result["nginx"]["processes"]), 2)

    def test_inline_shell_code_is_not_used_as_a_name(self):
        result = rows(proc(10, 1, "bash", "/usr/bin/bash", args=["bash", "-c", "rm -rf /tmp/x"]))
        self.assertEqual(list(result), ["bash"])


class LockingTests(unittest.TestCase):
    def test_desktop_processes_are_locked(self):
        result = rows(
            proc(10, 1, "Hyprland", "/usr/bin/Hyprland"),
            proc(11, 10, "qs", "/usr/bin/quickshell"),
            proc(12, 10, "zen-bin", "/opt/zen-bin"),
            proc(13, 1, "dbus-broker-lau", "/usr/bin/dbus-broker-launch", cgroup=USER_UNIT + "dbus-broker.service"),
        )
        self.assertTrue(result["Hyprland"]["locked"])
        self.assertTrue(result["quickshell"]["locked"])
        self.assertTrue(result["dbus-broker"]["locked"])
        self.assertFalse(result["zen-bin"]["locked"])

    def test_protected_ancestors_and_login_session_are_locked(self):
        result = rows(
            proc(5, 1, "sddm-helper", uid=0),
            proc(10, 5, "sh", "/usr/bin/sh"),
            proc(20, 1, "custom-wm", "/usr/bin/custom-wm"),
            proc(30, 10, "systemctl", "/usr/bin/systemctl", args=["systemctl", "start", "wayland-session-envelope"]),
            proc(31, 10, "foot", "/usr/bin/foot"),
            protected=[20],
        )
        self.assertTrue(result["sddm-helper"]["locked"])
        self.assertTrue(result["systemctl"]["locked"])
        self.assertFalse(result["foot"]["locked"])
        self.assertTrue(result["sh"]["locked"])
        self.assertTrue(result["custom-wm"]["locked"])


class KillTests(unittest.TestCase):
    def spawn(self, code: str) -> tuple[subprocess.Popen, str]:
        child = subprocess.Popen([sys.executable, "-c", code], stdout=subprocess.PIPE)
        self.addCleanup(child.stdout.close)
        self.addCleanup(child.wait)
        self.addCleanup(child.kill)
        child.stdout.readline()
        return child, f"{child.pid}:{process_list.read_stat(child.pid)[2]}"

    def run_script(self, *args: str) -> dict:
        result = subprocess.run([sys.executable, str(SCRIPT), *args], capture_output=True, text=True, check=True)
        return json.loads(result.stdout)

    def test_kill_ends_the_process(self):
        child, target = self.spawn("import time; print(flush=True); time.sleep(60)")
        self.assertTrue(self.run_script("kill", target)["ok"])
        self.assertIsNotNone(child.wait(1))

    def test_stubborn_process_offers_force(self):
        child, target = self.spawn(
            "import signal, time; signal.signal(signal.SIGTERM, signal.SIG_IGN); print(flush=True); time.sleep(60)")
        first = self.run_script("kill", target)
        self.assertEqual((first["ok"], first["canForce"]), (False, True))
        self.assertTrue(self.run_script("kill", "--force", target)["ok"])

    def test_reused_pid_is_left_alone(self):
        child, target = self.spawn("import time; print(flush=True); time.sleep(60)")
        self.run_script("kill", "--force", f"{child.pid}:1")
        time.sleep(0.1)
        self.assertIsNone(child.poll())

    def test_refuses_init(self):
        with self.assertRaises(ValueError):
            process_list.parse_target("1:0")


class ListTests(unittest.TestCase):
    def test_list_is_valid_and_hides_kernel_threads(self):
        result = process_list.list_command()
        self.assertGreater(result["total"], result["used"])
        names = {p["name"] for r in result["rows"] for p in r["processes"]}
        self.assertNotIn("kthreadd", names)
        ids = [r["id"] for r in result["rows"]]
        self.assertEqual(len(ids), len(set(ids)))


if __name__ == "__main__":
    unittest.main()
