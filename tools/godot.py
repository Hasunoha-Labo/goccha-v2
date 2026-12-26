"""Install the pinned editor, stage the Rust bridge, and run the client.

GODOT_BIN names an official editor to use in place of the downloaded one. GOCCHA_SMOKE_JOBS=1..10 is
how many Godot tests run at once. Each has a home of its own (marked with GOCCHA_ISOLATED_HOME) and
shares the imported project, so a test writes nothing into the project. A Godot script started by hand
without both HOME and GOCCHA_ISOLATED_HOME pointing to a scratch folder refuses to run, so it cannot
touch the player's settings or saves; stage the bridge first, or it runs the old rules. Import again
with --reimport when a picture looks out of date.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor
import errno
import filecmp
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
import time
from tempfile import TemporaryDirectory
from threading import Event, Thread

# Also when it is read as tools.godot, from the root.
sys.path.append(str(Path(__file__).resolve().parent))
from places import HELD, JOB, heard, place  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
CLIENT = ROOT / "client"
VERSION = "4.8-stable"
SHA256 = {
    "macos.arm64": "dfeed8673bc0795672fd895cec7ec0b0a7fe11185b1bff75cfe9883af6f1868a",
    "macos.x86_64": "257f25b6b488a922db01ada7bb417284d77b8655cde27bb7f52a2835db39fdde",
    "linux.arm64": "0d9b5588338eec74d190e0b48f2c5667a67dbfc6571be2ef1372a1363fdda8eb",
    "linux.x86_64": "df6cc1aa1dab73ae61bfe9607a4cbcd8e9d8312f1c2792bc7234c2c3bb3b8893",
}


def verify(binary: Path) -> Path:
    version = subprocess.check_output(
        [binary, "--headless", "--version"], text=True
    ).strip()
    if not version.startswith(VERSION.replace("-", ".") + ".official."):
        sys.exit(f"Expected official Godot {VERSION}, got {version} at {binary}")
    return binary


def editor() -> Path:
    if override := os.environ.get("GODOT_BIN"):
        return verify(Path(override).expanduser().resolve())
    system = {"Darwin": "macos", "Linux": "linux"}.get(platform.system())
    arch = platform.machine().replace("aarch64", "arm64")
    target = f"{system}.{arch}"
    if target not in SHA256:
        sys.exit(f"Unsupported Godot platform: {platform.system()} {arch}")
    cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache").resolve()
    folder = cache / "goccha-v2" / "godot" / VERSION / target
    name = f"Godot_v{VERSION}_{target}"
    program = "Godot.app/Contents/MacOS/Godot" if system == "macos" else name
    if not folder.exists():
        folder.parent.mkdir(parents=True, exist_ok=True)
        with TemporaryDirectory(dir=folder.parent) as temp:
            archive = Path(temp) / "godot.zip"
            unpack = Path(temp) / "unpacked"
            url = f"https://github.com/godotengine/godot-builds/releases/download/{VERSION}/{name}.zip"
            print(f"Installing Godot {VERSION} for {target}", flush=True)
            subprocess.run(
                ["curl", "-fsSL", "--retry", "3", "-o", archive, url], check=True
            )
            if hashlib.sha256(archive.read_bytes()).hexdigest() != SHA256[target]:
                sys.exit(f"SHA-256 mismatch for {name}.zip")
            if system == "macos":
                subprocess.run(["ditto", "-x", "-k", archive, unpack], check=True)
            else:
                subprocess.run(["unzip", "-q", archive, "-d", unpack], check=True)
            verify(unpack / program)
            try:
                unpack.rename(folder)
            except OSError as exc:
                # Another worktree can finish installing the same release first.
                if exc.errno not in (errno.EEXIST, errno.ENOTEMPTY):
                    raise
    return verify(folder / program)


def bridge_library(sources: Path = ROOT) -> Path:
    """Build the game's library from the checkout, or a copy of it, and say where Cargo put it."""
    # In a build folder of its own: Cargo goes by age and would take one for the other.
    elsewhere = ["--manifest-path", sources / "Cargo.toml", "--target-dir", sources / "target"]
    with heard() as speaking:
        output = subprocess.check_output(
            [
                "cargo",
                "build",
                "--locked",
                "-p",
                "goccha-bridge",
                "--message-format=json-render-diagnostics",
                *(elsewhere if sources != ROOT else []),
            ],
            cwd=ROOT,
            text=True,
            **speaking,
        )
    for message in map(json.loads, output.splitlines()):
        if (
            message["reason"] != "compiler-artifact"
            or message["target"]["name"] != "goccha_bridge"
        ):
            continue
        for name in message["filenames"]:
            library = Path(name)
            if library.suffix in (".dylib", ".so"):
                return library
    sys.exit("Missing goccha_bridge cdylib in Cargo build output")


def build_bridge() -> None:
    library = bridge_library()
    dest = CLIENT / "bin"
    dest.mkdir(exist_ok=True)
    staged_path = dest / library.name
    if staged_path.is_file() and filecmp.cmp(library, staged_path, shallow=False):
        return
    with TemporaryDirectory(dir=dest) as temp:
        staged = Path(temp) / library.name
        shutil.copy2(library, staged)
        staged.replace(staged_path)


WATCHDOG_SECONDS = 120
SLOW_SECONDS = WATCHDOG_SECONDS / 2
# A runtime error ends the function it is in, so the script may never reach its quit(). One that
# reports with push_error goes on to more failures and to its own quit, and is left to it.
RUNTIME_ERROR = b"SCRIPT ERROR:"
# Leave room for the backtrace, and for a script that quits all the same.
ERROR_GRACE_SECONDS = 1.5


def headless(binary: Path, env: dict[str, str], *args: str, client: Path | None = None, on_start=None) -> subprocess.CompletedProcess[str]:
    cmd = [binary, "--headless", *args]
    stop_on_error = "--import" not in args
    chunks: list[bytes] = []
    saw_error = False
    wakeup = Event()

    def reader(pipe) -> None:
        nonlocal saw_error
        tail = b""
        try:
            while chunk := os.read(pipe.fileno(), 4096):
                chunks.append(chunk)
                tail += chunk
                if stop_on_error and not saw_error and RUNTIME_ERROR in tail:
                    saw_error = True
                    wakeup.set()
                tail = tail[1 - len(RUNTIME_ERROR) :]
        except OSError:
            pass
        finally:
            wakeup.set()

    deadline = time.perf_counter() + WATCHDOG_SECONDS
    stopped = False
    with subprocess.Popen(
        cmd, cwd=CLIENT if client is None else client, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT
    ) as proc:
        if on_start is not None:
            on_start(proc)
        thread = Thread(target=reader, args=(proc.stdout,), daemon=True)
        thread.start()
        try:
            wakeup.wait(timeout=max(0.0, deadline - time.perf_counter()))
            grace = time.perf_counter() + ERROR_GRACE_SECONDS
            wait_until = min(deadline, grace) if saw_error else deadline
            try:
                proc.wait(timeout=max(0.0, wait_until - time.perf_counter()))
            except subprocess.TimeoutExpired:
                if not saw_error:
                    proc.kill()
                    proc.wait()
                    thread.join(timeout=1)
                    raise subprocess.TimeoutExpired(cmd, WATCHDOG_SECONDS, output=b"".join(chunks))
                stopped = True
                proc.terminate()
                try:
                    proc.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
            thread.join(timeout=1)
            assert proc.returncode is not None
            code = proc.returncode if not stopped or proc.returncode > 0 else 1
            return subprocess.CompletedProcess(cmd, code, b"".join(chunks).decode(errors="replace"))
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()


def checked_output(result: subprocess.CompletedProcess[str]) -> str:
    if result.returncode or "ERROR:" in result.stdout:
        print(result.stdout, file=sys.stderr)
        sys.exit(result.returncode or 1)
    return result.stdout


SMOKE = "res://tests/smoke.gd"
# At the client's root only: what Godot, the build and vendors put there.
SKIPPED_DIRS = {".godot", "bin", "addons"}
GODOT_HOOKS = frozenset(
    "_init _initialize _finalize _ready _enter_tree _exit_tree _process _physics_process _input _unhandled_input "
    "_unhandled_key_input _shortcut_input _gui_input _notification _draw _to_string _get _set _get_property_list "
    "_validate_property _property_can_revert _property_get_revert _get_minimum_size _has_point _make_custom_tooltip "
    "_get_drag_data _can_drop_data _drop_data _get_configuration_warnings".split()
)
GD_TOKEN = re.compile(r'"""[\s\S]*?"""|\'\'\'[\s\S]*?\'\'\'|"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'|#[^\n]*')
GD_FUNC = re.compile(r"^([ \t]*)(?:static\s+)?func\s+([A-Za-z_]\w*)\s*\(", re.M)
GD_DYN = re.compile(r"""\b(?:call|call_deferred|callv|has_method|Callable)\s*\([^)\n]*&?["']([A-Za-z_]\w*)["']""")


def uncalled_test_functions(client: Path) -> list[str]:
    """Functions in client/**/*_test.gd never referenced in client/**/*.gd outside comments, strings and defs.
    Indirect forms (string lists with call(name), scene [connection]s, uncommon callbacks, nested parens) are not recognised.
    """
    referenced, defined = set(), []
    for path in sorted(p for p in client.rglob("*.gd") if p.relative_to(client).parts[0] not in SKIPPED_DIRS):
        text = path.read_text(encoding="utf-8", errors="replace")
        no_comments = GD_TOKEN.sub(lambda m: "" if m[0].startswith("#") else m[0], text)
        code = GD_TOKEN.sub(lambda m: "\n" * m[0].count("\n"), text)
        if path.name.endswith("_test.gd"):
            rel = path.relative_to(client.parent if client.name == "client" else client).as_posix()
            defined.extend((rel, code.count("\n", 0, m.start()) + 1, m[2]) for m in GD_FUNC.finditer(code))
        referenced.update(re.findall(r"\b[A-Za-z_]\w*\b", GD_FUNC.sub(lambda m: m[1] + "func (", code)))
        referenced.update(GD_DYN.findall(no_comments))
    return [f"{rel}:{line} {name}" for rel, line, name in defined if name not in GODOT_HOOKS and name not in referenced]


def discover_tests(client: Path) -> list[str]:
    """The fixed smoke scene test, then every `*_test.gd` under the client."""
    found = sorted(
        "res://" + path.relative_to(client).as_posix()
        for path in client.rglob("*_test.gd")
        if path.relative_to(client).parts[0] not in SKIPPED_DIRS
    )
    return [SMOKE, *found]


def marker(script: str) -> str:
    return "GOCCHA_SMOKE_OK" if script == SMOKE else "GOCCHA_TEST_OK"


def isolated_env(home: str) -> dict[str, str]:
    return dict(
        os.environ,
        HOME=home,
        XDG_DATA_HOME=f"{home}/data",
        XDG_CACHE_HOME=f"{home}/cache",
        XDG_CONFIG_HOME=f"{home}/config",
        GOCCHA_ISOLATED_HOME=home,
        # For a test that has its inputs made by a tool, as client/actor/tests/worn_samples.gd does.
        GOCCHA_PYTHON=sys.executable,
    )


def split_frame_sample(output: str) -> tuple[str, str]:
    """Keep the latest engine sample without burying the script's last message."""
    lines = []
    sample = ""
    for line in output.splitlines(keepends=True):
        if line.startswith("Project FPS: "):
            sample = line.strip()
        else:
            lines.append(line)
    return "".join(lines), sample


def run_tests(binary: Path, scripts: list[str], jobs: int) -> None:
    def run(script: str) -> tuple[subprocess.CompletedProcess[str] | subprocess.TimeoutExpired, float]:
        start = time.perf_counter()
        with TemporaryDirectory() as home:
            # Scripts quit themselves. Runtime errors stop the child after a short
            # grace period; the subprocess watchdog bounds a silent hang.
            try:
                result = headless(binary, isolated_env(home), "--print-fps", "--script", script)
            except subprocess.TimeoutExpired as error:
                # Measure here, before waiting for earlier scripts in the pool.
                return error, time.perf_counter() - start
        return result, time.perf_counter() - start

    # Only the consumer reports errors, in the same order as a serial run.
    pool = ThreadPoolExecutor(max_workers=jobs)
    try:
        results = map(run, scripts) if jobs == 1 else pool.map(run, scripts)
        for script in scripts:
            try:
                result, elapsed = next(results)
                if isinstance(result, subprocess.TimeoutExpired):
                    raise result
                output = checked_output(result)
            except subprocess.TimeoutExpired as error:
                # TimeoutExpired holds bytes even in text mode, possibly
                # cut in the middle of a UTF-8 character.
                output, sample = split_frame_sample((error.output or b"").decode(errors="replace"))
                print(
                    f"Godot timed out: {script} after {elapsed:.3f}s (limit {error.timeout}s)\n"
                    f"{sample or '(no frame rate reported)'}\n"
                    f"{output[-4096:] or '(no Godot output)'}",
                    file=sys.stderr,
                )
                raise
            except (SystemExit, OSError, subprocess.SubprocessError):
                print(f"Godot failed: {script}", file=sys.stderr)
                raise
            print(split_frame_sample(output)[0], end="")
            print(f"godot-test {script} {elapsed:.3f}s", flush=True)
            if elapsed >= SLOW_SECONDS:
                print(
                    f"---> slow Godot test: {script} {elapsed:.3f}s "
                    f"(>= {SLOW_SECONDS:.0f}s, half of {WATCHDOG_SECONDS}s limit)",
                    flush=True,
                )
            # A script that fails to parse can still exit 0, so require its own marker.
            if marker(script) not in output.splitlines():
                sys.exit(f"Missing {marker(script)} from {script}")
    finally:
        pool.shutdown(cancel_futures=True)


def scene_argument(client: Path, scene: str) -> list[str]:
    """Godot arguments that start `scene` (relative to the client) instead of the main scene."""
    if not scene:
        return []
    relative = scene.removeprefix("res://")
    path = (client / relative).resolve()
    if path.suffix not in (".tscn", ".scn") or not path.is_relative_to(client.resolve()):
        sys.exit(f"Not a scene inside the client: {scene}")
    if not path.is_file():
        sys.exit(f"Missing scene: {scene}")
    return ["--scene", "res://" + path.relative_to(client.resolve()).as_posix()]


def smoke_jobs() -> int:
    raw = os.environ.get("GOCCHA_SMOKE_JOBS", "1")
    if raw not in map(str, range(1, 11)):
        sys.exit("GOCCHA_SMOKE_JOBS must be a whole number from 1 to 10")
    return int(raw)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=("setup", "smoke", "run", "check-tests"))
    parser.add_argument("--reimport", action="store_true")
    parser.add_argument(
        "target",
        nargs="?",
        default="",
        help="run: scene to start; smoke: only tests whose path contains this text. Which tests a "
        "change can break shows in what they use, not in their names: how people walk also counts "
        "for every script with somebody near the traveller, such as all that extend shop_stage.gd",
    )
    parser.add_argument("told", nargs="?", default="", help="run: what the scene is told, such as seed=<n>")
    args = parser.parse_args()
    if args.told and not args.told.startswith("seed="):
        parser.error(f"expected seed=<n>, got {args.told}")
    command = args.command
    if command == "check-tests":
        if problems := uncalled_test_functions(CLIENT):
            sys.exit("Uncalled test functions in client/**/*_test.gd:\n" + "\n".join(f"  {p}" for p in problems))
        return
    start = time.perf_counter()
    scene = scene_argument(CLIENT, args.target) if command == "run" else []
    tests = [t for t in discover_tests(CLIENT) if args.target in t]
    if command == "smoke" and not tests:
        sys.exit(f"No Godot test matches {args.target!r}")
    jobs = smoke_jobs() if command == "smoke" else 1
    binary = editor()
    if command == "setup":
        print(f"Godot {VERSION}: {binary}")
        return
    if command == "run":
        os.environ.setdefault(HELD, str(JOB))  # Whoever wants to play waits for nobody.
    before_build = time.perf_counter()
    # Not inside the place below: a cargo with something to compile takes its own (cargo-place.sh), of the size
    # it needs, and one without takes none. Inside, five compilers would count as the one core of a test.
    build_bridge()
    if command == "run":
        import_client(binary, args.reimport)
        os.chdir(CLIENT)
        os.execv(binary, [str(binary), *scene, "--", args.told])
    built = time.perf_counter()
    # Every script has a time limit, so a single one is a short job.
    what = f"just smoke {args.target}".rstrip()
    with place(min(jobs, len(tests)), what, short=len(tests) == 1):
        began = time.perf_counter()
        cached = import_client(binary, args.reimport)
        imported = time.perf_counter()
        run_tests(binary, tests, jobs)
        finished = time.perf_counter()
    print(
        f"bridge={built - before_build:.3f}s "
        f"import={imported - began:.3f}s ({'cached' if cached else 'checked'}) "
        f"tests={len(tests)} smoke={finished - imported:.3f}s "
        f"total={finished - start:.3f}s jobs={jobs}"
    )


def import_client(binary: Path, again: bool) -> bool:
    """Import the project unless nothing changed since the last time. True if so."""
    from import_cache import fingerprint

    # Godot 4.8 on macOS crashes on exit if the first import hot-loads the bridge.
    # Register it before startup so clean and warm worktrees load it identically.
    registry = CLIENT / ".godot" / "extension_list.cfg"
    registry.parent.mkdir(exist_ok=True)
    if not registry.exists():
        registry.write_text("res://goccha.gdextension\n", encoding="utf-8")
    stamp = registry.parent / "goccha-import.sha256"
    cached = (
        not again
        and stamp.is_file()
        and stamp.read_bytes() == fingerprint(CLIENT, binary).encode()
    )
    if not cached:
        stamp.unlink(missing_ok=True)
        with TemporaryDirectory() as home:
            checked_output(headless(binary, isolated_env(home), "--import"))
        stamp.write_bytes(fingerprint(CLIENT, binary).encode())
    return cached


if __name__ == "__main__":
    try:
        main()
    except (OSError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
