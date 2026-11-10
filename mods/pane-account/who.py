"""Which account a hand-started agent runs on (macOS port).

    python3 -X utf8 who.py <terminal address>

Herdr only knows a terminal's shell argv, so an agent typed into the shell ("claude2", "codex3")
leaves the pane header without an account. This finds the shell's claude / codex child and reads,
from that process, its arguments and the variable that picks the account: CLAUDE_CONFIG_DIR
(claude2 = ~/.claude-2) or CODEX_HOME (codexN = ~/.local/share/codex-accounts/codexN).
Prints {"account", "agent", "model", "pid"} as JSON, or {"error"} with exit code 1.
Reads processes of the same user; the environment comes from sysctl(KERN_PROCARGS2).
"""

import ctypes
import json
import os
import re
import subprocess
import sys

KERN_PROCARGS2 = 49
libc = ctypes.CDLL("libc.dylib", use_errno=True)


def processes():
    """{pid: (parent pid, program name)} for every process now."""
    out = {}
    try:
        r = subprocess.run(["ps", "-A", "-o", "pid=,ppid=,comm="], capture_output=True, text=True)
    except OSError:
        return out
    for line in r.stdout.splitlines():
        parts = line.split(None, 2)
        if len(parts) == 3 and parts[0].isdigit() and parts[1].isdigit():
            out[int(parts[0])] = (int(parts[1]), os.path.basename(parts[2].strip()))
    return out


def args_and_env(pid):
    """A process's arguments and environment (same user, no admin)."""
    mib = (ctypes.c_int * 3)(1, KERN_PROCARGS2, pid)
    size = ctypes.c_size_t(0)
    if libc.sysctl(mib, 3, None, ctypes.byref(size), None, 0) != 0:
        raise OSError(ctypes.get_errno(), "sysctl size")
    buf = ctypes.create_string_buffer(size.value)
    if libc.sysctl(mib, 3, buf, ctypes.byref(size), None, 0) != 0:
        raise OSError(ctypes.get_errno(), "sysctl read")
    raw = buf.raw[: size.value]
    argc = int.from_bytes(raw[:4], "little")
    chunks = [c for c in raw[4:].split(b"\0")]
    start = next((i for i, c in enumerate(chunks) if c), len(chunks))
    argv = [c.decode("utf-8", "replace") for c in chunks[start:start + argc]]
    env = {}
    for item in chunks[start + argc:]:
        if not item:
            break
        k, sep, v = item.decode("utf-8", "replace").partition("=")
        if sep and k:
            env[k] = v
    return argv, env


def norm(path):
    return os.path.normpath(os.path.expanduser(path)) if path else ""


def account_for(agent, env, home):
    """The account name from the variable that picked it, else None."""
    if agent == "claude":
        cfg = norm(env.get("CLAUDE_CONFIG_DIR", ""))
        if not cfg or cfg == norm(os.path.join(home, ".claude")):
            return "claude"
        try:
            with open(os.path.join(home, ".config", "herdr-app", "shared.json"), encoding="utf-8") as f:
                for a in json.load(f).get("sessions.claude", {}).get("accounts", []):
                    if a.get("config") and norm(a["config"]) == cfg:
                        return a["name"]
        except Exception:
            pass
        m = re.search(r"\.claude-(\d+)$", cfg)
        return f"claude{m.group(1)}" if m else None
    cdx = norm(env.get("CODEX_HOME", ""))
    if not cdx or cdx == norm(os.path.join(home, ".codex")):
        return "codex"
    m = re.search(r"codex-accounts/(codex\d*)$", cdx)
    return m.group(1) if m else None


def model_flag(argv):
    for i, w in enumerate(argv[:-1]):
        if w in ("--model", "-m"):
            return argv[i + 1]
        if w.startswith("--model="):
            return w.split("=", 1)[1]
    return None


def main():
    if len(sys.argv) < 2:
        print(json.dumps({"error": "usage: who.py <terminal>"}))
        return 1
    home = os.path.expanduser("~")
    r = subprocess.run(["hc", "get", sys.argv[1], "--json"], capture_output=True, text=True)
    try:
        terminal = json.loads(r.stdout)
    except ValueError:
        print(json.dumps({"error": f"no data for {sys.argv[1]}"}))
        return 1
    shell = terminal.get("pid")
    fg = terminal.get("foreground") or {}
    found = None
    if fg.get("pid") and fg.get("name") in ("claude", "codex"):
        found = (int(fg["pid"]), fg["name"])
    if not found and shell:
        procs = processes()
        kids = {}
        for pid, (ppid, _name) in procs.items():
            kids.setdefault(ppid, []).append(pid)
        # Breadth first under the shell: the nearest claude / codex (shell wrappers in between).
        queue, seen, depth_max = [(int(shell), 0)], set(), 3
        while queue and not found:
            pid, depth = queue.pop(0)
            for c in sorted(kids.get(pid, [])):
                if c in seen:
                    continue
                seen.add(c)
                name = procs[c][1]
                if name in ("claude", "codex"):
                    found = (c, name)
                    break
                if depth < depth_max and name in ("node", "sh", "zsh", "bash", "env"):
                    queue.append((c, depth + 1))
    if not found:
        print(json.dumps({"error": "no claude / codex under this shell"}))
        return 1

    pid, agent = found
    try:
        argv, env = args_and_env(pid)
    except Exception as e:
        print(json.dumps({"error": f"no pude leer el proceso {pid}: {e}"}))
        return 1
    account = account_for(agent, env, home)
    if not account:
        print(json.dumps({"error": "carpeta de cuenta desconocida", "agent": agent, "pid": pid}))
        return 1
    print(json.dumps({"account": account, "agent": agent, "model": model_flag(argv), "pid": pid}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
