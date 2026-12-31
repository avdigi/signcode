"""Runs one real signing session and prints what the host would receive.

  python3 -I Tests/integration/live_session.py <signcode> <seconds> [stop|cancel|close-stdin]

Turns the camera on. Exits non-zero if the camera or app is left running.
"""
import json, subprocess, sys, threading, time
binary, seconds, how = sys.argv[1], float(sys.argv[2]), (sys.argv[3] if len(sys.argv) > 3 else "stop")
t0 = time.time()
p = subprocess.Popen([binary, "session"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
seen = []
def read():
    for line in p.stdout:
        e = json.loads(line); seen.append((time.time() - t0, e))
        if e["type"] == "transcript" and not e["final"]: continue
        print(f"{time.time()-t0:5.1f}s", {k: v for k, v in e.items() if k != "v"}, flush=True)
r = threading.Thread(target=read); r.start()
time.sleep(seconds)
print(f"{time.time()-t0:5.1f}s -- {how}", flush=True)
if how == "close-stdin": p.stdin.close()
else: p.stdin.write(json.dumps({"type": how}) + "\n"); p.stdin.flush()
try: p.wait(60)
except subprocess.TimeoutExpired: p.kill(); sys.exit("FAILED: session never ended")
r.join(3); time.sleep(1)
left = subprocess.run(["pgrep", "-f", "SignCode.app/Contents/MacOS/signcode agent"], capture_output=True, text=True).stdout.split()
kinds = [e["type"] for _, e in seen]
assert kinds and kinds[-1] == "ended", "no 'ended' event"
assert not left, f"camera process still running: {left}"
print("ok: ended,", kinds.count("transcript"), "transcript updates, nothing left running")
