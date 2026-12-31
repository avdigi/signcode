// The camera page: preview, buttons, and the WebRTC connection (WebKit's own).
// Signalling, the call address and all credentials stay in Swift.
let cameraPageHTML = #"""
<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; media-src blob: mediastream:">
<style>
:root{color-scheme:light dark;font:13px/1.4 -apple-system,system-ui,sans-serif}
*{box-sizing:border-box}
html,body{height:100%}
body{margin:0;padding:10px;display:flex;flex-direction:column;gap:8px;background:Canvas;color:CanvasText;-webkit-user-select:none;user-select:none}
#cam{position:relative;border-radius:10px;overflow:hidden;background:#000;aspect-ratio:4/3;flex:none}
#cam.off video{visibility:hidden}
body.nopreview #cam{display:none}
video{width:100%;height:100%;object-fit:cover;transform:scaleX(-1);display:block}
#rec{position:absolute;top:8px;left:8px;padding:3px 8px;border-radius:999px;background:#c62828;color:#fff;font-weight:600;font-size:12px}
#cam.off #rec{background:#555}
#status{font-weight:600}
#text{flex:1;min-height:0;overflow-y:auto;overflow-wrap:anywhere;-webkit-user-select:text;user-select:text}
#tentative{opacity:.55}
#btns{display:flex;gap:8px}
button{flex:1;font:inherit;font-weight:600;min-height:34px;border-radius:8px}
</style></head><body>
<div id="cam"><video id="v" autoplay playsinline muted></video><div id="rec" role="status">Camera starting</div></div>
<div id="status" aria-live="polite">Starting…</div>
<div id="text"><span id="locked"></span> <span id="tentative"></span></div>
<div id="btns"><button id="done">Done</button></div>
<script>
"use strict";
const $ = (id) => document.getElementById(id);
const post = (m) => window.webkit.messageHandlers.signcode.postMessage(m);
const fail = (code, e) => post({ kind: "failed", code, message: String((e && e.message) || e) });
let stream = null, pc = null, dc = null, outbox = [], seq = 0, over = false;

$("done").onclick = () => post({ kind: "button", action: "stop" });

window.aslShow = (s) => {
  if (s.status !== undefined) $("status").textContent = s.status;
  if (s.locked !== undefined) {
    $("locked").textContent = s.locked; $("tentative").textContent = s.tentative;
    $("text").scrollTop = $("text").scrollHeight;
  }
  if (s.finishing) $("done").disabled = true;
};

window.aslOpenCamera = async (cfg) => {
  document.body.classList.toggle("nopreview", !cfg.preview);
  try {
    stream = await navigator.mediaDevices.getUserMedia({ audio: false,
      video: { width: { ideal: 1280 }, height: { ideal: 720 }, frameRate: { ideal: cfg.fps, max: 30 } } });
  } catch (e) {
    return fail(e.name === "NotAllowedError" ? "camera_denied" : e.name === "NotFoundError" ? "no_camera" : "camera_failed", e);
  }
  if (over) return window.aslCameraOff();
  $("v").srcObject = stream; $("rec").textContent = "Camera on";
  stream.getVideoTracks()[0].onended = () => { if (!over) fail("camera_lost", "The camera was disconnected."); };
  post({ kind: "camera_on" });
};

window.aslCall = async (cfg) => {
  if (over || !stream) return;
  try {
    pc = new RTCPeerConnection({ iceServers: cfg.iceServers });
    pc.addTransceiver("audio", { direction: "sendonly" });   // Sign-Speak expects an (empty) audio section first
    const track = stream.getVideoTracks()[0];
    track.contentHint = "motion";                            // hands move fast: keep the frame rate
    const sender = pc.addTrack(track, stream), p = sender.getParameters();
    p.encodings = (p.encodings && p.encodings.length ? p.encodings : [{}]).map((e) => ({ ...e, maxBitrate: cfg.maxKbps * 1000, maxFramerate: cfg.fps }));
    p.degradationPreference = "maintain-framerate";
    sender.setParameters(p).catch(() => {});
    dc = pc.createDataChannel(cfg.channel);
    dc.onopen = () => outbox.splice(0).forEach((m) => dc.send(m));
    dc.onmessage = (e) => post({ kind: "event", data: String(e.data) });
    dc.onclose = () => { if (!over) fail("connection_lost", "The connection to Sign-Speak closed."); };
    pc.onconnectionstatechange = () => { if (pc.connectionState === "failed" && !over) fail("connection_failed", "The connection to Sign-Speak failed."); };
    const found = [];
    pc.onicecandidate = ({ candidate }) => { found.push(candidate); queueMicrotask(() => { if (found.length) post({ kind: "candidates", fragment: fragment(found.splice(0)) }); }); };
    await pc.setLocalDescription(await pc.createOffer());
    post({ kind: "offer", sdp: pc.localDescription.sdp });
    if (cfg.stats) setInterval(stats, 3000);
  } catch (e) { fail("webrtc_failed", e); }
};
window.aslAnswer = async (sdp) => { try { await pc.setRemoteDescription({ type: "answer", sdp }); } catch (e) { fail("webrtc_failed", e); } };
window.aslSend = (json) => {
  const m = JSON.stringify({ ...JSON.parse(json), event_id: "asl_" + (++seq) });
  if (dc && dc.readyState === "open") dc.send(m); else outbox.push(m);
};

// RFC 8840 fragment for trickle ICE.
function fragment(cands) {
  const byMid = new Map();
  for (const c of cands) if (c && c.candidate) byMid.set(c.sdpMid, [...(byMid.get(c.sdpMid) || []), "a=" + c.candidate]);
  const lines = [...byMid].flatMap(([mid, list]) => {
    const t = pc.getTransceivers().find((x) => x.mid === mid);
    return [`m=${t ? t.receiver.track.kind : "audio"} 9 UDP/TLS/RTP/SAVPF 0`, `a=mid:${mid}`, ...list];
  });
  if (cands.some((c) => !c || !c.candidate)) lines.push("a=end-of-candidates");
  return lines.join("\r\n") + "\r\n";
}
async function stats() {
  if (!pc || over) return;
  (await pc.getStats()).forEach((s) => { if (s.type === "outbound-rtp" && s.kind === "video")
    post({ kind: "stats", w: s.frameWidth || 0, h: s.frameHeight || 0, fps: Math.round(s.framesPerSecond || 0), kbps: Math.round((s.targetBitrate || 0) / 1000), limit: s.qualityLimitationReason || "" }); });
}

// Camera off, connection still open for the final text.
window.aslCameraOff = () => {
  if (stream) stream.getTracks().forEach((t) => { t.onended = null; t.stop(); });
  $("v").srcObject = null; $("cam").classList.add("off"); $("rec").textContent = "Camera off";
  post({ kind: "camera_off", live: stream ? stream.getTracks().filter((t) => t.readyState === "live").length : 0 });
};
window.aslClose = () => { over = true; window.aslCameraOff(); if (pc) pc.close(); post({ kind: "closed" }); };
</script></body></html>
"""#
