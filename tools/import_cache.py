"""Reuse imports only in the current checkout, never across CI runs."""

import hashlib
from pathlib import Path


def fingerprint(client: Path, binary: Path) -> str:
    digest = hashlib.sha256()

    def record(path: Path) -> None:
        stat = path.stat()
        digest.update(str(path).encode() + b"\0")
        digest.update(
            f"{stat.st_ino}:{stat.st_size}:{stat.st_mtime_ns}:{stat.st_ctime_ns}\n".encode()
        )

    record(binary)
    record(Path(__file__))
    for path in sorted(client.rglob("*")):
        relative = path.relative_to(client)
        if relative.parts[0] == "bin" or not path.is_file():
            continue
        if relative.parts[0] == ".godot":
            if relative.parts[1] not in {
                "imported",
                "global_script_class_cache.cfg",
                "uid_cache.bin",
                "extension_list.cfg",
            }:
                continue
        # Plain game scripts are loaded from source at startup. Editor tools
        # and named classes can affect imports or the global class index.
        if path.suffix == ".gd" and relative.parts[0] != "addons":
            script = path.read_bytes()
            if b"@tool" not in script and b"class_name" not in script:
                digest.update(str(relative).encode() + b"\0")
                continue
        record(path)
    return digest.hexdigest()
