#!/usr/bin/env python3
"""Pack proof evidence for lossless Actions transport, including colon names."""

from pathlib import Path, PurePosixPath
import hashlib
import io
import json
import os
import stat
import sys
import tarfile


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def path_ok(name):
    p = PurePosixPath(name)
    return (name and bool(p.parts) and not p.is_absolute() and p.as_posix() == name
            and all(part not in ("", ".", "..") for part in p.parts)
            and "\\" not in name and "\x00" not in name
            and p.parts[0] != "products")


def content_sha(data):
    return hashlib.sha256(data).hexdigest()


def archive_meta(path):
    with path.open("rb") as source:
        return {"sha256": hashlib.file_digest(source, "sha256").hexdigest(),
                "size": path.stat().st_size}


def source_files(root):
    require(root.is_dir() and not root.is_symlink(), "invalid evidence root")
    for folder, dirs, files in os.walk(root, followlinks=False):
        here = Path(folder)
        if here == root and "products" in dirs:
            # These three authenticated binaries are already transported by
            # the separate original early product artifact, not discarded.
            require(not (root / "products").is_symlink(), "linked product dir")
            dirs.remove("products")
        for dirname in dirs:
            require((here / dirname).is_dir() and not (here / dirname).is_symlink(),
                    f"not an ordinary evidence directory: {dirname}")
        for name in files:
            item = here / name
            require(stat.S_ISREG(item.lstat().st_mode), f"not an ordinary evidence file: {item}")
            rel = item.relative_to(root).as_posix()
            require(path_ok(rel), f"invalid evidence path: {rel}")
            yield rel, item


def build(entries, output):
    receipt = []
    names = set()
    with tarfile.open(fileobj=output, mode="w", format=tarfile.PAX_FORMAT) as archive:
        for name, data in entries:
            require(path_ok(name) and name not in names, f"invalid or duplicate member {name}")
            names.add(name)
            member = tarfile.TarInfo(name)
            member.size = len(data)
            member.mode = 0o644
            member.mtime = 0
            archive.addfile(member, io.BytesIO(data))
            receipt.append({"path": name, "size": len(data), "sha256": content_sha(data)})
    require(receipt, "refuse empty proof archive")
    return receipt


def verify(source, expected, sink):
    require(expected and len({m["path"] for m in expected}) == len(expected),
            "empty or repeated manifest member")
    with tarfile.open(fileobj=source, mode="r:") as archive:
        members = archive.getmembers()
        require(len(members) == len(expected), "archive member count differs")
        for member, row in zip(members, expected, strict=True):
            require(path_ok(member.name) and member.name == row["path"] and member.isfile()
                    and member.size == row["size"] and member.mode == 0o644
                    and member.mtime == 0 and member.uid == 0 and member.gid == 0,
                    f"invalid archive member: {member.name}")
            stream = archive.extractfile(member)
            require(stream is not None, f"missing member bytes: {member.name}")
            with stream:
                data = stream.read()
            require(len(data) == row["size"] and content_sha(data) == row["sha256"],
                    f"member bytes differ: {member.name}")
            sink(member.name, data)


def unique(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, f"duplicate JSON key {key}")
        result[key] = value
    return result


def pack(root, archive, manifest):
    entries = sorted(source_files(root))
    with archive.open("xb") as out:
        members = build(((rel, item.read_bytes()) for rel, item in entries), out)
    receipt = {"schema": 1, "excluded": ["products/"], "archive": archive_meta(archive),
               "members": members}
    with manifest.open("x") as out:
        json.dump(receipt, out, indent=2)
        out.write("\n")
    # Re-read bytes and every member before transport; a pack failure is
    # not a successful checkpoint.
    with archive.open("rb") as source:
        verify(source, members, lambda _name, _data: None)
    print(f"Retained {len(members)} exact evidence files, archive {receipt['archive']}")


def unpack(archive, manifest, output):
    receipt = json.loads(manifest.read_text(), object_pairs_hook=unique)
    require(receipt["schema"] == 1 and receipt["excluded"] == ["products/"]
            and archive_meta(archive) == receipt["archive"], "proof archive digest differs")
    output.mkdir(parents=True)  # Output must not already exist.
    def write(name, data):
        path = output / name
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("xb") as out:
            out.write(data)
    with archive.open("rb") as source:
        verify(source, receipt["members"], write)
    print(f"Authenticated {len(receipt['members'])} original evidence files")


def check_checkpoint(archive, manifest, final):
    receipt = json.loads(manifest.read_text(), object_pairs_hook=unique)
    require(receipt["schema"] == 1 and receipt["excluded"] == ["products/"]
            and archive_meta(archive) == receipt["archive"], "checkpoint archive digest differs")
    require(any(row["path"] == "gates.tsv" for row in receipt["members"]), "missing checkpoint gates")
    def compare(name, data):
        path = final / name
        require(path.is_file() and not path.is_symlink(), f"missing checkpoint file: {name}")
        later = path.read_bytes()
        if name == "gates.tsv":
            require(data.endswith(b"\n") and later.startswith(data) and len(later) > len(data),
                    "final gates do not retain original native statuses")
        else:
            require(later == data, f"checkpoint evidence changed: {name}")
    with archive.open("rb") as source:
        verify(source, receipt["members"], compare)
    print(f"Final evidence retains all {len(receipt['members'])} native checkpoint files")


if __name__ == "__main__":
    command, *args = sys.argv[1:]
    require(len(args) == 3, "expected exactly three paths")
    if command == "pack":
        pack(*map(Path, args))
    elif command == "unpack":
        unpack(*map(Path, args))
    elif command == "check-checkpoint":
        check_checkpoint(*map(Path, args))
    else:
        raise SystemExit(2)
