"""Signing in Codex, end to end, with a stand-in camera and model.

  swift build && python3 -I tests/integration/codex_flow.py <codex-binary> [hook|tool|direct ...]

direct: SignCode's hook and MCP server on their own.
hook:   the real Codex, plugin installed in a throwaway home, hook approved.
        `$sign` must not reach the model.
tool:   the same, hook not approved: the model calls `listen`.
Run `tool` on a quiet Mac: Codex can ask the model before a slow-starting
MCP server has loaded, and then there is no `listen` to call.
Nothing here opens the Codex app: the link it would open is written to a file.
"""
import http.server, json, os, pathlib, shutil, subprocess, sys, tempfile, threading, time, urllib.parse
ROOT = pathlib.Path(__file__).resolve().parents[2]
BIN = ROOT / ".build/debug/signcode"
CHAT = "019b3c52-1a2b-7c3d-8e4f-0123456789ab"
CAMERA = r'''#!/usr/bin/python3 -I
import json, os, select, sys, time
def say(**e): print(json.dumps({"v": 2, **e}), flush=True)
open(os.environ["HOME"] + "/camera", "a").write("on\n")
say(type="state", state="signing"); say(type="transcript", locked="Fix the", tentative="login", uncertain=[], final=False, unconfirmed=False)
wait = 1.0 if os.path.exists(os.environ["HOME"] + "/press-done") else 20
ready = select.select([sys.stdin], [], [], wait)[0]
kind = json.loads(sys.stdin.readline() or '{"type":"cancel"}')["type"] if ready else "stop"
open(os.environ["HOME"] + "/camera", "a").write(kind + "\n")
if kind == "stop":
    time.sleep(.3); say(type="transcript", locked="Fix the login bug & add 1+1 tests.", tentative="", uncertain=[], final=True, unconfirmed=False, confidence=0.97)
say(type="ended", reason="stopped" if kind == "stop" else "canceled")
'''
FULL = "Fix the login bug & add 1+1 tests."

class Home:
    def __init__(s, done=True):
        s.dir = pathlib.Path(os.path.realpath(tempfile.mkdtemp(prefix="signcode-codex-"))); (s.dir / ".local/bin").mkdir(parents=True); (s.dir / "work").mkdir(); (s.dir / "tmp").mkdir()
        cam = s.dir / "camera.py"; cam.write_text(CAMERA); cam.chmod(0o755); s.link = s.dir / "link"
        w = s.dir / ".local/bin/signcode"          # Codex passes few variables on to an MCP server
        w.write_text(f'#!/bin/sh\nexport HOME="{s.dir}" TMPDIR="{s.dir}/tmp/" SIGNCODE_TEST_SESSION="{cam}" SIGNCODE_TEST_LINK_FILE="{s.link}"\nexec "{BIN}" "$@"\n'); w.chmod(0o755)
        if done: (s.dir / "press-done").touch()
        s.bin = str(w)
        s.env = {k: v for k, v in os.environ.items() if not k.startswith(("CODEX", "OPENAI"))} | {"HOME": str(s.dir), "CODEX_HOME": str(s.dir / ".codex")}
    def placed(s, seconds=15):
        end = time.time() + seconds
        while time.time() < end:
            if s.link.exists() and s.link.read_text():
                u = urllib.parse.urlsplit(s.link.read_text()); return u.path.strip("/"), urllib.parse.parse_qs(u.query)["prompt"][0]
            time.sleep(.1)
        raise AssertionError("no text was placed")
    def camera(s): return (s.dir / "camera").read_text().split() if (s.dir / "camera").exists() else []
    def close(s): shutil.rmtree(s.dir, ignore_errors=True)

def hook(h, prompt, **more):
    r = subprocess.run([h.bin, "codex-hook"], input=json.dumps({"prompt": prompt, "session_id": CHAT, "hook_event_name": "UserPromptSubmit", **more}), text=True, capture_output=True, timeout=10)
    assert r.returncode == 0, r; return json.loads(r.stdout) if r.stdout.strip() else None

def direct():
    h = Home(done=False)
    try:
        assert hook(h, "Fix the bug") is None and hook(h, "What is $sign?") is None and hook(h, "$sign", agent_id="x") is None and not h.camera()
        t = time.time(); a = hook(h, "$sign In auth.ts:"); took = time.time() - t
        assert a["decision"] == "block" and "Camera on" in a["reason"] and took < 3, (a, took)
        time.sleep(1); assert h.camera() == ["on"] and not h.link.exists()
        a = hook(h, "$sign"); assert "Camera off" in a["reason"], a      # again means Done
        assert h.placed() == (CHAT, "In auth.ts: " + FULL), h.placed()
        time.sleep(.5); assert h.camera() == ["on", "stop"]
        h.link.unlink(); (h.dir / "press-done").touch(); hook(h, "$sign"); assert h.placed() == (CHAT, FULL)      # and works again after
    finally: h.close()
    h = Home(done=False)
    try:
        p = subprocess.Popen([h.bin, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        def ask(i, m, **q): p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": i, "method": m, "params": q}) + "\n"); p.stdin.flush()
        ask(1, "initialize", protocolVersion="2025-06-18"); assert json.loads(p.stdout.readline())["result"]["serverInfo"]["name"] == "signcode"
        ask(2, "tools/call", name="listen", arguments={}); time.sleep(1)
        ask(3, "tools/call", name="listen", arguments={}); r = json.loads(p.stdout.readline()); assert r["id"] == 3 and r["result"]["isError"], r
        p.stdin.write('{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":2}}\n'); p.stdin.flush(); time.sleep(1)
        assert h.camera() == ["on", "cancel"] and not h.link.exists(), h.camera()
        p.stdin.close(); p.wait(8)
    finally: h.close()

class Model(http.server.BaseHTTPRequestHandler):
    asked = []
    def log_message(self, *a): pass
    def do_GET(self): self.send_response(404); self.end_headers()
    def do_POST(self):
        n = int(self.headers.get("content-length", 0)); raw = self.rfile.read(n)
        if not self.path.endswith("/responses"): self.send_response(404); self.end_headers(); return
        body = json.loads(raw) if raw[:1] == b"{" else {}; Model.asked.append(body)
        names = [(t.get("name"), None) for t in body.get("tools", [])] + [(x.get("name"), t.get("name")) for t in body.get("tools", []) for x in t.get("tools", [])]
        listen = next(((a, b) for a, b in names if a and a.endswith("listen")), None)
        called = any(i.get("type") == "function_call_output" for i in body.get("input", []))
        if listen and not called:
            item = {"type": "function_call", "id": "f1", "call_id": "c1", "name": listen[0], "arguments": "{}", **({"namespace": listen[1]} if listen[1] else {})}
        else: item = {"type": "message", "id": "m1", "role": "assistant", "content": [{"type": "output_text", "text": "Your words are in the message box."}]}
        self.send_response(200); self.send_header("content-type", "text/event-stream"); self.end_headers()
        for e in ({"type": "response.created", "response": {"id": "r1"}}, {"type": "response.output_item.done", "item": item},
                  {"type": "response.completed", "response": {"id": "r1", "usage": {"input_tokens": 1, "output_tokens": 1, "total_tokens": 2, "input_tokens_details": None, "output_tokens_details": None}}}):
            self.wfile.write(f"event: {e['type']}\ndata: {json.dumps(e)}\n\n".encode())

def real(codex, approved):
    Model.asked.clear(); srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Model); threading.Thread(target=srv.serve_forever, daemon=True).start(); h = Home()
    try:
        c = h.dir / ".codex"; c.mkdir()
        (c / "config.toml").write_text(f'model = "test-model"\nmodel_provider = "stand_in"\napproval_policy = "never"\n[model_providers.stand_in]\nname = "stand-in"\nbase_url = "http://127.0.0.1:{srv.server_port}/v1"\nwire_api = "responses"\nrequest_max_retries = 0\nstream_max_retries = 0\n[analytics]\nenabled = false\n')
        run = lambda *a, t=40: subprocess.run([codex, *a], env=h.env, cwd=h.dir / "work", text=True, capture_output=True, stdin=subprocess.DEVNULL, timeout=t)
        shutil.copytree(ROOT / "codex-plugin", h.dir / "plugin")
        r = run("plugin", "marketplace", "add", str(h.dir / "plugin")); assert r.returncode == 0, r
        r = run("plugin", "add", "signcode@signcode"); assert r.returncode == 0, r
        r = run("exec", "--skip-git-repo-check", "--json", *(["--dangerously-bypass-hook-trust"] if approved else []), "$sign")
        out = r.stdout[-1500:] + r.stderr[-1500:]
        try: chat, text = h.placed(10)
        except AssertionError as e: raise AssertionError(f"{e}; camera {h.camera()}; model asked {len(Model.asked)}x; {out}")
        thread = next((json.loads(l).get("thread_id") for l in r.stdout.splitlines() if '"thread.started"' in l), None)
        assert text == FULL and chat == thread, (chat, thread, text, out)
        assert (len(Model.asked) == 0) if approved else (len(Model.asked) == 2 and FULL not in json.dumps(Model.asked)), (len(Model.asked), out)
        print("     ", out.strip().splitlines()[-1][:200])
    finally: srv.shutdown(); h.close()

if __name__ == "__main__":
    codex, names, bad = sys.argv[1], sys.argv[2:] or ["direct", "hook", "tool"], 0
    for n in names:
        try: {"direct": direct, "hook": lambda: real(codex, True), "tool": lambda: real(codex, False)}[n](); print("ok  ", n, flush=True)
        except (AssertionError, subprocess.TimeoutExpired) as e: bad += 1; print("FAIL", n, e, flush=True)
    sys.exit(bad)
