"""Builds site/index.html from site/index.template.html, embedding the
recorded Sign-Speak session (text only) used by the replay."""
import json, pathlib
root = pathlib.Path(__file__).resolve().parent.parent
st = {"tentative": "t", "finalizing": "z", "final": "f"}
frames = []
for line in (root / "Tests/ASLCodeCoreTests/Fixtures/live-continuous-2026-12-17.jsonl").read_text().splitlines():
    o = json.loads(line)
    if o["type"] in ("slr.transcript.delta", "slr.transcript.done"):
        frames.append([[s["text"], "f" if o["type"].endswith("done") else st.get(s.get("status"), "t")] for s in o["segments"]])
data = json.dumps(frames, ensure_ascii=False).replace("</", "<\\/")
html = (root / "site/index.template.html").read_text().replace("__FRAMES__", data)
(root / "site/index.html").write_text(html)
print(f"site/index.html: {len(frames)} frames, {len(html)} bytes")
