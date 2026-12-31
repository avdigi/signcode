"""Drives `signcode edit FILE` in a pseudo-terminal, as Codex's Ctrl+G does.

Usage: python3 -I tests/integration/edit_pty.py <signcode-binary> <scenario>
Scenarios that never touch the camera: esc-at-menu, editor-fallback.
Scenario `live <seconds>` starts a real session, waits, presses Enter.
"""
import os, pty, sys, time, select, tempfile

def run(binary, keys, env_extra=None, seed="Refactor the parser and ", timeout=60):
    fd, path = tempfile.mkstemp(suffix=".md"); os.write(fd, seed.encode()); os.close(fd)
    env = dict(os.environ, **(env_extra or {}))
    pid, master = pty.fork()
    if pid == 0:
        os.execve(binary, [binary, "edit", path], env)
    out = b""
    def pump(t):
        nonlocal out
        end = time.time() + t
        while time.time() < end:
            r, _, _ = select.select([master], [], [], 0.1)
            if r:
                try: out += os.read(master, 65536)
                except OSError: return
    for delay, key in keys:
        pump(delay)
        os.write(master, key)
    deadline = time.time() + timeout
    status = None
    while time.time() < deadline:
        pump(0.2)
        wpid, st = os.waitpid(pid, os.WNOHANG)
        if wpid: status = os.waitstatus_to_exitcode(st); break
    result = open(path).read()
    os.unlink(path)
    return status, result, out.decode(errors="replace")

if __name__ == "__main__":
    binary, scenario = sys.argv[1], sys.argv[2]
    seed = "Refactor the parser and "
    if scenario == "esc-at-menu":
        st, text, _ = run(binary, [(1.0, b"\x1b")])
        assert st == 0 and text == seed, (st, text); print("ok esc-at-menu: exit 0, draft unchanged")
    elif scenario == "editor-fallback":
        st, text, _ = run(binary, [(1.0, b"e")], {"SIGNCODE_FALLBACK_EDITOR": "/usr/bin/sed -i '' s/parser/lexer/"})
        assert st == 0 and text == "Refactor the lexer and ", (st, text); print("ok editor-fallback: real editor ran on the draft")
    elif scenario == "cancel-live":
        st, text, screen = run(binary, [(1.0, b" "), (8.0, b"\x1b")])
        assert st == 0 and text == seed, (st, text); print("ok cancel-live: camera session canceled, draft unchanged")
    elif scenario == "live":
        secs = float(sys.argv[3])
        st, text, screen = run(binary, [(1.0, b" "), (secs, b"\r")], timeout=30)
        print("exit", st); print("RESULT:", repr(text))
        assert st == 0 and text.startswith(seed.rstrip())
