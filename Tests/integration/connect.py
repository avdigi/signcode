"""`signcode connect` and `disconnect` with the real programs, in a throwaway home.

  scripts/build-app.sh && python3 -I tests/integration/connect.py claude <claude-binary> | codex <codex-binary>
"""
import json, os, pathlib, shutil, subprocess, sys, tempfile
ROOT = pathlib.Path(__file__).resolve().parents[2]
host, tool = sys.argv[1], sys.argv[2]
home = pathlib.Path(os.path.realpath(tempfile.mkdtemp(prefix="signcode-connect-")))
try:
    shutil.copytree(ROOT / "build/SignCode.app", home / "Applications/SignCode.app")
    env = {k: v for k, v in os.environ.items() if not k.startswith(("CLAUDE", "CODEX", "ANTHROPIC", "OPENAI"))}
    # Foundation takes the home folder from CFFIXED_USER_HOME, everything else from HOME.
    env |= {"HOME": str(home), "CFFIXED_USER_HOME": str(home), "CODEX_HOME": str(home / ".codex"), "CLAUDE_CONFIG_DIR": str(home / ".claude"), host.upper() + "_BIN": tool}
    (home / ".codex").mkdir(); (home / ".claude").mkdir()
    def run(*a):
        r = subprocess.run([home / "Applications/SignCode.app/Contents/MacOS/signcode", *a], env=env, cwd=home, text=True, capture_output=True, stdin=subprocess.DEVNULL, timeout=100)
        print("    ", (r.stdout + r.stderr).strip().replace("\n", "\n      ")); return r.returncode
    data = home / "Library/Application Support/SignCode"
    def on():
        if host == "codex": return '[plugins."signcode@signcode"]' in (home / ".codex/config.toml").read_text()
        f = home / ".claude/settings.json"; return f.exists() and json.loads(f.read_text()).get("enabledPlugins", {}).get("signcode@signcode") is True
    cached = lambda: sorted(p.parent.name for p in (home / f".{host}").rglob(("register.tsx" if host == "claude" else "SKILL.md")) if "cache" in p.parts)
    for again in range(2):          # the second time is an update
        assert run("connect", host) == 0 and on() and (data / f"{host}-plugin/.connected").exists() and cached(), cached()
        assert os.path.realpath(home / ".local/bin/signcode") == str(home / "Applications/SignCode.app/Contents/MacOS/signcode")
    assert run("disconnect", host) == 0 and not on() and not (data / f"{host}-plugin").exists()
    print("ok  ", host)
finally: shutil.rmtree(home, ignore_errors=True)
