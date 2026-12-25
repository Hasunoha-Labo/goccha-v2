"""One queue for all heavy work on this machine: builds, tests, captures and review checks.

A job asks for a number of cores and starts by age. Cores that the oldest cannot use yet go to a younger one
that fits into them: see `may_start`. The system lets go of a file lock when its holder dies, so a killed job
frees its place without any cleanup.

Only a machine with the file CORES takes part, and the number in it is what all jobs share. Without
it, only captures and local review checks queue, over all cores. `just queue` shows who is where.
This file also runs outside the checkout, with the Python of macOS: see `install` and cargo-place.sh.

Take part: `uv run --locked python -B tools/places.py install <folder of all worktrees>`, and again after
this file or cargo-place.sh has changed. A cargo under that folder then queues too. A new number in
CORES counts at once, also for those that wait. Take it back: remove .cargo/config.toml in that folder
(before cargo-place.sh, or cargo breaks), and CORES to end the whole queue. Nothing is built again.

A checkout whose folder name stands on a line of FIRST has its waiting jobs let past the others, one at a
time, and stops nothing that runs. It counts at once; take the line out when the hurry is over. The others go
on beside it in the cores that are left, so do not use it where CORES is 12 or less.

A time limit counts from the start, not from the wait. Work inside another job uses that one's place.
`just run`, scripts and built programs started by hand, and cargo outside the folder do not queue. A
cargo that no recipe started waits in silence, because it would repeat what is said on later builds.
"""

from contextlib import contextmanager
import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

CORES = Path.home() / ".config/goccha-v2/queue-cores"
FIRST = Path.home() / ".config/goccha-v2/queue-first"  # Checkouts that go first, a folder name a line.
QUEUE = Path.home() / ".cache/goccha-v2/queue"
OTHERS = 4  # What `install` leaves to everything else on the machine.
JOB = 5  # Cores of a capture or of one cargo command other than a check.
CHECK = 2  # Cores of one `cargo check` or `cargo clippy`. It may use JOB, but only for seconds, and fits beside a single smoke.
SHORT = 3  # Kept for jobs that hardly ever run long, so that they never wait behind those that do.
HELD = "GOCCHA_PLACE"  # Cores of the place that a parent holds.
SAY = "GOCCHA_QUEUE_SAY"  # Where to speak when cargo reads, keeps and repeats the standard error.
PAUSE = 0.5  # Seconds between two looks at the queue.
CARGO_WAIT = 1800
GONE = 3


class NoTurn(RuntimeError):
    """The wait ended before the job began."""


def told():
    """The cores that all jobs share on a machine that takes part."""
    try:
        text = CORES.read_text().strip()
    except FileNotFoundError:
        return None
    return int(text) if text.isdecimal() else max(1, (os.cpu_count() or 1) - OTHERS)


def limit(short):
    if short:
        return SHORT
    shared = told()
    return (os.cpu_count() or 1) if shared is None else max(1, shared - SHORT)


def held():
    return int(os.environ.get(HELD) or 0)


def workers():
    """How many processes a pool may start here."""
    return held() or os.cpu_count() or 1


def say(line):
    try:
        os.write(int(os.environ.get(SAY) or 2), f"queue: {line}\n".encode())
    except (OSError, ValueError):
        pass  # Nobody listens.


@contextmanager
def heard():
    """For a child whose output is read: how it still says that it waits."""
    fd = fcntl.fcntl(2, fcntl.F_DUPFD, 9)  # cargo-place.sh uses the lower ones.
    try:
        yield {"env": {**os.environ, SAY: str(fd)}, "pass_fds": [fd]}
    finally:
        os.close(fd)


def hold(path):
    file = path.open("a")
    try:
        fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return file
    except BlockingIOError:
        file.close()


@contextmanager
def alone(lane):
    """Only for moments: nobody else takes a number, starts or looks for the dead meanwhile."""
    deadline = time.monotonic() + 20
    while not (gate := hold(lane / "gate")):
        if time.monotonic() > deadline:
            raise TimeoutError("nobody gets through the gate")
        time.sleep(0.01)
    with gate:
        yield


def living(lane):
    """The notes of the living, oldest first. Drops the tickets of the dead."""
    notes = []
    for ticket in sorted(lane.glob("[0-9]*")):
        if dead := hold(ticket):
            ticket.unlink(missing_ok=True)  # Its owner may just have left by itself.
            dead.close()
        else:
            try:
                note = json.loads(ticket.read_text())
                notes.append({"what": "?", "who": "?", **note, "cores": int(note["cores"]), "ticket": ticket})
            except (FileNotFoundError, ValueError, TypeError, KeyError):
                pass  # It just left, or it was killed while it wrote.
    return notes


def goes_first(who):
    try:
        return who in FIRST.read_text().splitlines()
    except (OSError, ValueError):
        return False


def in_order(notes):
    """Those who run, then those who wait, by age. Only one marked as first is let past the others,
    and the next one when that has ended, so that the others go on beside it.
    """
    running = [note for note in notes if note.get("started")]
    waiting = [note for note in notes if not note.get("started")]
    if not any(note.get("first") for note in running):
        passing = next((note for note in waiting if note.get("first")), None)
        waiting.sort(key=lambda note: note is not passing)
    return running + waiting


def ahead(notes, ticket):
    """Those of `notes` who run or go before this one, in their order."""
    notes = in_order(notes)
    before = notes[: [each["ticket"] for each in notes].index(ticket)]
    # A younger job that runs without its turn, such as one inside another, counts only for those after it.
    return [o for o in before if o["ticket"] < ticket or o.get("first") or o.get("passed")]


def held_up(before, output):
    """Whether a job that runs and itself calls cargo may be waiting for the build folder this cargo has locked."""
    return any(o.get("started") and o.get("target") and output.startswith(o["target"] + "/") for o in before)


def may_start(before, note, most):
    """Whether a job fits beside `before`, those who run or go before it, in their order.

    It may pass one that waits, but only while jobs that did not pass that one keep it out, and only if
    all who passed leave it room once those have ended. So nobody is passed for ever: from the moment it would
    fit without them, it waits only for those who passed it before. The one let past the others is never passed itself.
    A job that itself calls cargo passes nobody: `held_up` lets cargos start for it, whatever is free.
    """
    cores = note["cores"]
    running = [each for each in before if each.get("started")]
    used = sum(each["cores"] for each in running)
    if before and used + cores > most:
        return False
    for older in before:
        if older.get("started"):
            continue
        if used + older["cores"] <= most:
            used += older["cores"]  # It starts as soon as it looks.
            continue
        passed = sum(each["cores"] for each in running if each.get("passed") and each["ticket"] > older["ticket"])
        kept_out = used - passed + older["cores"] > most
        no_room = passed + cores + older["cores"] > most
        if note.get("target") or older.get("first") or not kept_out or no_room:
            return False
    return not before or used + cores <= most


def enter(lane, note):
    """Take a number. A cargo that has one already keeps it."""
    lane.mkdir(parents=True, exist_ok=True)
    with alone(lane):
        if "cargo" in note:
            for other in living(lane):
                if other.get("cargo") == note["cargo"]:
                    return other["ticket"], None
        last = max((int(ticket.name) for ticket in lane.glob("[0-9]*")), default=0)
        own = lane / f"{last + 1:09}"
        lock = hold(own)
        own.write_text(json.dumps(note))
        return own, lock


def described(note):
    since = (
        time.strftime(" since %H:%M", time.localtime(note["started"]))
        if note.get("started")
        else ""
    )
    return f"{note['what']} ({note['who']}, {note['cores']} cores){since}"


def wait(lane, own, note, seconds=None, check=lambda: None, output=""):
    """Until `may_start` lets it, or it cannot wait."""
    start, said = time.monotonic(), None
    while True:
        check()
        with alone(lane):
            now = json.loads(own.read_text())
            if not now.get("started") and now.get("first", False) != goes_first(now["who"]):
                now["first"] = not now.get("first")
                own.write_text(json.dumps(now))
            before = ahead(living(lane), own)
            most = limit(lane.name == "short")
            free = may_start(before, note, most)
            if free or held_up(before, output) or now.get("started"):
                if not now.get("started"):
                    # Those it passes have to count it, though it is younger.
                    passed = free and not all(o.get("started") for o in before)
                    own.write_text(json.dumps({**now, "started": time.time(), "passed": passed}))
                break
        place = sum(not o.get("started") for o in before) + 1
        running = "; ".join(described(o) for o in before if o.get("started"))
        line = f"number {place} in line for {note['cores']} of {most} cores. Running: {running or 'nothing'}"
        if line != said:
            said = line
            say(line)
        if seconds is not None and time.monotonic() - start >= seconds:
            raise NoTurn(
                f"NOT STARTED, still {len(before)} before this one after {seconds} s. Try again later"
            )
        time.sleep(PAUSE)
    if said is not None:
        say(f"starting after a wait of {time.monotonic() - start:.0f} s")


def yield_to_others(pid=0):
    # macOS refuses os.nice to a caller that is already at the end of the scale.
    if os.getpriority(os.PRIO_PROCESS, pid) < 15:
        os.setpriority(os.PRIO_PROCESS, pid, 15)


@contextmanager
def place(
    cores,
    what,
    *,
    short=False,
    elsewhere=0,
    target=None,
    seconds=None,
    check=lambda: None,
):
    """Hold `cores` cores while the block runs, and yield the lock's file, or None without one.

    Pass the file on to a child that has to keep the place when this process is killed. A job inside
    another uses that one's place; asking for more than it has, it is counted but never waits.
    `elsewhere` are the cores on a machine that does not take part; without it, only machines that
    do queue. `target` is the build folder of a job that calls cargo by itself.
    """
    takes_part, above = told() is not None, held()
    cores = cores if takes_part else elsewhere
    if above >= cores:
        yield None
        return
    lane = QUEUE / ("short" if short else "long")
    note = {"cores": cores, "what": what, "who": Path(__file__).resolve().parents[1].name}
    if target:
        note["target"] = os.path.realpath(target)
    own = lock = None
    try:
        try:
            own, lock = enter(lane, {**note, "started": time.time()} if above else note)
            wait(lane, own, note, seconds, check)
        except (OSError, ValueError) as error:
            say(f"out of order, going on without a place ({error})")
        if takes_part:
            yield_to_others()
        before = os.environ.get(HELD)
        os.environ[HELD] = str(cores)
        try:
            yield lock
        finally:
            if before is None:
                del os.environ[HELD]
            else:
                os.environ[HELD] = before
    finally:
        if lock:
            own.unlink(missing_ok=True)
            lock.close()


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False


def process(pid, field):
    return subprocess.run(
        ["ps", "-o", f"{field}=", "-p", str(pid)], stdout=subprocess.PIPE, text=True
    ).stdout.strip()


def cargo_of(pid):
    """The cargo above this compiler or test. `cargo run` becomes what it runs, so then there is none."""
    table = subprocess.run(["ps", "-axo", "pid=,ppid=,comm="], stdout=subprocess.PIPE, text=True).stdout
    above = {int(line[0]): (int(line[1]), line[2]) for line in (row.split(None, 2) for row in table.splitlines())}
    parent = pid
    while (parent := above.get(parent, (0, ""))[0]) > 1:
        if Path(above.get(parent, (0, ""))[1].strip()).name == "cargo":
            return parent
    return pid


def keep(own, lock, pid):
    """Leave a child behind that holds the place for as long as cargo lives."""
    if os.fork():
        lock.close()
        return
    try:
        os.setsid()
        null = os.open(os.devnull, os.O_RDWR)
        for fd in range(3):
            os.dup2(null, fd)
        # Cargo waits for the end of these pipes.
        os.closerange(3, lock.fileno())
        os.closerange(lock.fileno() + 1, 256)
        while alive(pid):
            time.sleep(0.3)
        own.unlink(missing_ok=True)
    finally:
        os._exit(0)


def cargo(caller, command):
    """A place for the whole cargo command that `command` belongs to, taken by its first compiler or test."""
    pid = cargo_of(caller)
    output = (
        os.path.realpath(command[command.index("--out-dir") + 1])
        if "--out-dir" in command
        else ""
    )
    words = [
        Path(word).name if word.startswith("/") else word
        for word in process(pid, "args").split()
    ]
    # `cargo clippy` starts a `cargo check` for its work, so it is one here too.
    short = next((word for word in words[1:] if word[0] not in "+-"), "") in ("check", "c")
    # Cargo compiles a dependency in that one's folder, so the build folder tells the checkout.
    built = Path(output or command[0]).parts
    who = built[built.index("target") - 1] if "target" in built[1:] else Path.cwd().name
    note = {
        "cores": CHECK if short else JOB,
        "what": " ".join(words)[:70],
        "who": who,
        "cargo": pid,
    }
    lane = QUEUE / ("short" if short else "long")
    own, lock = enter(lane, note)
    if lock:
        keep(own, lock, pid)

    def check():
        if not alive(pid) or os.getppid() == 1:
            sys.exit(GONE)

    try:
        wait(lane, own, note, CARGO_WAIT, check, output)
    except NoTurn:
        # The next compiler of this cargo must not wait as long again.
        with alone(lane):
            own.write_text(json.dumps({**json.loads(own.read_text()), "started": time.time()}))
        raise
    for each in {pid, caller}:
        yield_to_others(each)


def install(folder):
    """Let every cargo under `folder` take a place. Removing .cargo/config.toml there takes it back."""
    mark = "# Lets every cargo under this folder take a place in the queue of heavy work (goccha-v2, tools/places.py).\n"
    home = Path(os.environ.get("CARGO_HOME") or Path.home() / ".cargo")
    dest = Path(folder).resolve() / ".cargo"
    config = dest / "config.toml"
    if os.environ.get("RUSTC_WRAPPER") or any(
        path.exists() and "wrapper" in path.read_text()
        for path in (home / "config.toml", home / "config")
    ):
        sys.exit("queue: cargo already has a rustc wrapper here. Chain the two by hand")
    if config.exists() and not config.read_text().startswith(mark):
        sys.exit(f"queue: {config} is somebody else's")
    dest.mkdir(exist_ok=True)
    here = Path(__file__).resolve().parent
    shim = dest / "cargo-place.sh"
    quoted = json.dumps(str(shim))
    text = (
        f"{mark}# To switch off: remove this file, then cargo-place.sh.\n[build]\njobs = {JOB}\nrustc-wrapper = {quoted}\n\n"
        f"[target.'cfg(all())']\nrunner = [{quoted}, \"--run\"]\n"
    )
    # The config comes last: cargo never sees it without the script it names.
    for path, data in (
        (dest / "places.py", (here / "places.py").read_text()),
        (shim, (here / "cargo-place.sh").read_text()),
        (config, text),
    ):
        with tempfile.NamedTemporaryFile("w", dir=dest, delete=False) as new:
            new.write(data)
        os.chmod(new.name, 0o755 if path == shim else 0o644)
        os.replace(new.name, path)
    if told() is None:
        CORES.parent.mkdir(parents=True, exist_ok=True)
        CORES.write_text(f"{max(1, (os.cpu_count() or 1) - OTHERS)}\n")
    print(f"queue: {told()} cores for all jobs ({CORES}), cargo by {config}")


def show():
    if told() is None:
        print(f"This machine does not take part: there is no {CORES}")
    for name in ("short", "long"):
        lane = QUEUE / name
        notes = []
        if lane.exists():
            with alone(lane):
                notes = in_order(living(lane))
        print(
            f"{name}: {sum(n['cores'] for n in notes if n.get('started'))} of {limit(name == 'short')} cores in use"
        )
        for note in notes:
            print(
                f"  {'running' if note.get('started') else 'waiting'}  {described(note)}{', goes first' if note.get('first') else ''}"
            )


if __name__ == "__main__":
    mode, *rest = sys.argv[1:] or ["show"]
    if mode == "cargo":
        cargo(int(rest[0]), rest[1:])
    elif mode == "install":
        install(*rest)
    else:
        show()
