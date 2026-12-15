"""Exercise install and hook with a temporary home and inert substitutes for launchctl and agy."""
import json
import os
import plistlib
import shlex
import subprocess
import tempfile
from pathlib import Path

companion = Path(__file__).resolve().parents[1] / "antigravity-companion"
with tempfile.TemporaryDirectory() as tmp:
    home = Path(tmp) / "Test & User's Mac"
    tools = home / ".local/bin"
    tools.mkdir(parents=True)
    for name in ["launchctl", "agy"]:
        stub = tools / name
        stub.write_text("#!/bin/sh\nexit 0\n")
        stub.chmod(0o700)
    env = dict(os.environ, HOME=str(home), PATH=f"{tools}:/usr/bin:/bin")
    subprocess.run(["bash", companion / "install.sh"], env=env, check=True, capture_output=True)
    script = home / ".local/share/nommeter/antigravity-limits.py"
    plist = next((home / "Library/LaunchAgents").glob("*.plist"))
    assert plistlib.loads(plist.read_bytes())["ProgramArguments"][1] == str(script)
    settings = home / ".gemini/antigravity-cli/settings.json"
    assert shlex.split(json.loads(settings.read_text())["statusLine"]["command"]) == [str(script), "statusline"]
    hooks = home / ".gemini/config/plugins/nommeter-limits/hooks.json"
    command = shlex.split(json.loads(hooks.read_text())["nommeter-limits"]["Stop"][0]["command"])
    assert command == ["/usr/bin/python3", str(script), "hook-stop"]

    def hook():
        response = subprocess.run(command, input=b"{}", env=env, timeout=3, check=True, capture_output=True)
        assert response.stdout.strip() == b"{}"

    root = home / ".gemini/nommeter"
    requests = root / "requests"
    request = requests / "refresh-request"
    minutes = requests / "refresh-minutes"
    other = home / "outside"
    other.write_text("unchanged")
    os.utime(other, (1, 1))
    request.symlink_to(other)
    hook()
    assert other.read_text() == "unchanged"
    request.unlink()
    os.link(other, request)
    hook()
    assert other.read_text() == "unchanged"
    request.unlink()
    os.mkfifo(request)
    hook()
    request.unlink()
    os.mkfifo(minutes)
    (root / "antigravity-limits.json").write_text('{"checkedAt":"2020-01-01T00:00:00Z"}')
    hook()
    assert request.read_text().strip().endswith("Z")
    modified = request.stat().st_mtime_ns
    hook()
    assert request.stat().st_mtime_ns == modified
    requests.rename(root / "previous")
    requests.symlink_to(home, target_is_directory=True)
    hook()
    assert not (home / "refresh-request").exists()
    requests.unlink()
    subprocess.run(["bash", companion / "uninstall.sh"], env=env, check=True, capture_output=True)
    assert "statusLine" not in json.loads(settings.read_text())
print("Companion install, request safety, cooldown and uninstall checks passed.")
