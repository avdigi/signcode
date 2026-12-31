"""Drives the real Claude Code terminal app with the SignCode mod loaded.

  python3 -I tests/integration/claude_tui.py <claude-binary> <mod-folder> [scenario ...]

The camera helper and the model are stand-ins (no camera, no network, no cost),
and Claude Code runs on a throwaway config. What's checked is what the model
would really receive after the person presses Enter.

The extra scenario `real-camera` uses the installed SignCode app instead: it turns
the camera on for a few seconds and connects to Sign-Speak.
"""
import http.server, json, os, pty, re, select, shutil, signal, struct, subprocess, sys, tempfile, termios, fcntl, threading, time

HELPER = r'''#!/usr/bin/python3 -I
import json, os, sys, threading, time
log = open(os.environ["ASL_TEST_LOG"], "a", buffering=1)
def say(**e): print(json.dumps({"v": 2, **e}), flush=True)
def t(l, w="", final=False, u=()): say(type="transcript", locked=l, tentative=w, uncertain=list(u), final=final, unconfirmed=False, confidence=0.97)
log.write("start\n")
def talk():
    say(type="state", state="connecting"); time.sleep(.2); say(type="state", state="signing")
    for a, b in [("", "Fix the"), ("Fix the login bug", "and"), ("Fix the login bug", "and add")]:
        time.sleep(.25); t(a, b)
    while True: time.sleep(1.5); t("Fix the login bug", "and add"); time.sleep(1.5); t("Fix the login bug", "and add three")
threading.Thread(target=talk, daemon=True).start()
for line in sys.stdin:
    kind = json.loads(line)["type"]; log.write(kind + "\n")
    if kind == "stop":
        say(type="state", state="finishing"); time.sleep(1.0)
        t("Fix the login bug and add three tests.", final=True)
    say(type="ended", reason="stopped" if kind == "stop" else "canceled"); break
log.write("exit\n")
'''

RECORDER = '''#!/bin/sh
"$HOME/.local/bin/signcode" "$@" | /usr/bin/tee -a "$ASL_TEST_LOG"
'''

class Model(http.server.BaseHTTPRequestHandler):
    prompts = []
    def log_message(self, *a): pass
    def do_HEAD(self): self.send_response(200); self.end_headers()
    def do_GET(self): self.send_response(404); self.end_headers()
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("content-length", 0))) or b"{}")
        if "/messages" not in self.path or "count_tokens" in self.path:
            self.send_response(404); self.end_headers(); return
        if body.get("tools"):                        # the conversation itself, not titles and the like
            said = []
            for m in body["messages"]:
                if m["role"] != "user": continue
                c = m["content"]
                said += [t for t in ([c] if isinstance(c, str) else [b.get("text", "") for b in c]) if "login bug" in t]
            Model.prompts.append(said or ["(no signed text)"])
        self.send_response(200); self.send_header("content-type", "text/event-stream"); self.end_headers()
        def ev(kind, **d): self.wfile.write(f"event: {kind}\ndata: {json.dumps({'type': kind, **d})}\n\n".encode())
        ev("message_start", message={"id": "msg_1", "type": "message", "role": "assistant", "model": body.get("model", "m"), "content": [],
           "stop_reason": None, "stop_sequence": None, "usage": {"input_tokens": 1, "output_tokens": 1}})
        ev("content_block_start", index=0, content_block={"type": "text", "text": ""})
        ev("content_block_delta", index=0, delta={"type": "text_delta", "text": "Understood."})
        ev("content_block_stop", index=0)
        ev("message_delta", delta={"stop_reason": "end_turn", "stop_sequence": None}, usage={"output_tokens": 2})
        ev("message_stop")

class Claude:
    def __init__(self, binary, mod, port, helper_path=None):
        self.dir = tempfile.mkdtemp(prefix="signcode-tui-")
        work = os.path.realpath(os.path.join(self.dir, "work")); cfg = os.path.join(self.dir, "cfg"); os.makedirs(work); os.makedirs(cfg)
        helper = os.path.join(self.dir, "helper"); open(helper, "w").write(RECORDER if helper_path else HELPER); os.chmod(helper, 0o755)
        self.log = os.path.join(self.dir, "log"); open(self.log, "w").close()
        key = "not-a-real-key-for-local-test"
        json.dump({"hasCompletedOnboarding": True, "theme": "dark", "customApiKeyResponses": {"approved": [key[-20:]], "rejected": []},
                   "projects": {work: {"hasTrustDialogAccepted": True, "hasCompletedProjectOnboarding": True}}}, open(os.path.join(cfg, ".claude.json"), "w"))
        env = {k: v for k, v in os.environ.items() if not k.startswith(("CLAUDE", "ANTHROPIC"))}
        env.update(CLAUDE_CONFIG_DIR=cfg, ANTHROPIC_API_KEY=key, ANTHROPIC_BASE_URL=f"http://127.0.0.1:{port}", SIGNCODE_BIN=helper, ASL_TEST_LOG=self.log,
                   DISABLE_AUTOUPDATER="1", CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC="1", TERM="xterm-256color")
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(work); os.execve(binary, [binary, "--plugin-dir", mod], env)
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 130, 0, 0))
        self.raw = b""
    def pump(self, seconds):
        end = time.time() + seconds
        while time.time() < end:
            if select.select([self.fd], [], [], .05)[0]:
                try: self.raw += os.read(self.fd, 65536)
                except OSError: return
    def text(self): return re.sub(r"\x1b\[[0-9;?<>=]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(\x07|\x1b\\)|\x1b[()=>78][B0]?", "", self.raw.decode(errors="replace"))
    def wait(self, what, seconds=25):
        end = time.time() + seconds
        while time.time() < end:
            if what(): return
            self.pump(.15)
        raise AssertionError("timed out; screen tail:\n" + self.text()[-1800:] + "\nhelper: " + repr(self.events()) + "\nprompts: " + repr(Model.prompts))
    def seen(self, s): return re.sub(r"\s", "", s) in re.sub(r"\s", "", self.text())
    def type(self, s): os.write(self.fd, s.encode()); self.pump(.4)
    def events(self): return open(self.log).read().split()
    def close(self):
        try: os.kill(self.pid, signal.SIGTERM)
        except ProcessLookupError: pass
        self.pump(.5)
        try: os.kill(self.pid, signal.SIGKILL)
        except ProcessLookupError: pass
        os.waitpid(self.pid, 0); os.close(self.fd); shutil.rmtree(self.dir, ignore_errors=True)

FULL = "Fix the login bug and add three tests."
def sign(c, arg=""):
    c.type("/sign" + arg); c.type("\r"); c.wait(lambda: c.seen("and add"))
def sent(c, n=1): c.wait(lambda: len(Model.prompts) >= n); return Model.prompts[n - 1][-1]

def done(c):
    c.type("/sign"); c.type("\r"); c.wait(lambda: c.events()[-1:] == ["exit"]); c.pump(1)
def sign_and_send(c):
    sign(c); done(c)
    assert not Model.prompts, Model.prompts               # nothing is sent until Enter
    c.type("\r")
    assert sent(c) == FULL, Model.prompts
    c.pump(3); assert c.events() == ["start", "stop", "exit"], c.events()   # the camera stays off
def add_to_it(c):
    sign(c); done(c); c.type(" Quickly."); c.type("\r")
    assert sent(c) == FULL + " Quickly.", Model.prompts
def real_camera(c):
    """The installed app, for real: camera on, connected, Done, camera off. Nobody needs to sign."""
    c.type("/sign"); c.type("\r"); raw = lambda: open(c.log).read()
    c.wait(lambda: '"signing"' in raw(), 40); c.pump(3); c.type("/sign"); c.type("\r")
    c.wait(lambda: not subprocess.run(["pgrep", "-f", "SignCode.app/Contents/MacOS/signcode"], capture_output=True).stdout, 50)
    assert '"camera_off"' in raw() and '"ended"' in raw() and not Model.prompts, (raw(), Model.prompts)
    print(raw())
SCENARIOS = {"send": sign_and_send, "add": add_to_it}

if __name__ == "__main__":
    binary, mod, names = sys.argv[1], os.path.abspath(sys.argv[2]), sys.argv[3:] or list(SCENARIOS)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Model); threading.Thread(target=server.serve_forever, daemon=True).start()
    bad = 0
    for name in names:
        Model.prompts.clear(); c = Claude(binary, mod, server.server_port, "real" if name == "real-camera" else None)
        try:
            c.wait(lambda: c.seen("Sign") or c.seen("shortcuts")); c.pump(1.5)
            (real_camera if name == "real-camera" else SCENARIOS[name])(c); print("ok  ", name, flush=True)
        except AssertionError as e: bad += 1; print("FAIL", name, e, flush=True)
        finally: c.close()
    sys.exit(bad)
