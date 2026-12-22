"""Measure release costs without staging a test library in the real client."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import godot

binary = godot.editor()
output = subprocess.check_output(
    ["cargo", "rustc", "--release", "--locked", "-p", "goccha-bridge",
     "--target-dir", "target/region-probe", "--message-format=json-render-diagnostics", "--", "--cfg", "test"],
    cwd=ROOT, text=True,
)
library, = (Path(name) for msg in map(json.loads, output.splitlines())
            if msg["reason"] == "compiler-artifact" and msg["target"]["name"] == "goccha_bridge"
            for name in msg["filenames"] if name.endswith((".so", ".dylib")))
with tempfile.TemporaryDirectory() as temp:
    # The bridge reads its definitions from content/ beside the project, as in the repository.
    (Path(temp) / "content").symlink_to(ROOT / "content", target_is_directory=True)
    project = Path(temp) / "client"
    (project / "bin").mkdir(parents=True)
    shutil.copy2(library, project / "bin")
    shutil.copy2(godot.CLIENT / "goccha.gdextension", project)
    (project / "project.godot").write_text("config_version=5\n")
    (project / ".godot").mkdir()
    (project / ".godot/extension_list.cfg").write_text("res://goccha.gdextension\n")
    (project / "probe.gd").write_text("""extends SceneTree
func _initialize():
    if GocchaExplore.region_budget():
        print("GOCCHA_TEST_OK")
    quit()
""")
    godot.CLIENT = project
    env = dict(os.environ, HOME=temp, XDG_DATA_HOME=temp, XDG_CONFIG_HOME=temp, XDG_CACHE_HOME=temp)
    result = godot.headless(binary, env, "--quit-after", "120", "--script", "res://probe.gd")
    output = godot.checked_output(result)
    print(output, end="")
    if "GOCCHA_TEST_OK" not in output.splitlines():
        sys.exit("Missing region probe marker")
