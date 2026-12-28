#!/usr/bin/env python3
"""Compare the exact pinned Rust XSH mkswap on owned regular files only.

No block device, symlink, FIFO, mount, activation, or privilege operations.
The pure candidate does not perform these writes. This is an opt-in test
oracle with temporary regular files; random UUID bytes alone are normalized.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import stat
import struct
import subprocess
import tempfile

PIN = "4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f"
ENTROPY = bytes(range(15)) + b"\xff"


def initial(size):
    return bytes((index * 31 + 17) % 251 for index in range(size))


def expected(original, page):
    if len(original) < page * 10:
        return None
    result = bytearray(original)
    result[:1024] = bytes(1024)
    result[1024:1540] = bytes(516)
    struct.pack_into("<II", result, 1024, 1, len(original) // page - 1)
    result[1036:1052] = ENTROPY
    result[page-10:page] = b"SWAPSPACE2"
    return bytes(result)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("receipt", type=Path)
    args = parser.parse_args()
    with args.reference.open("rb") as executable:
        assert hashlib.file_digest(executable, "sha256").hexdigest() == PIN
    page = os.sysconf("SC_PAGE_SIZE")
    assert page == 4096, "The recorded native fixture matrix is Linux x86-64, 4 KiB page only"
    rows = []
    with tempfile.TemporaryDirectory(prefix="bpoz106-swap-owned-") as temp:
        root = Path(temp)
        script = root / "query.xsh"
        script.write_text('''match linux.mkswap(fp"{args[0]}") {
  Ok(_) => { print "ok" }
  Err(failure) => { print f"ERR {failure.message}" }
}
''')
        for index, size in enumerate((0, page, 10 * page - 1, 10 * page, 10 * page + 1,
                                      11 * page - 1, 11 * page, 1024 * 1024)):
            # Open a new regular file with exclusive creation in our private
            # directory. No path argument comes from user input.
            path = root / f"owned-{index}.img"
            original = initial(size)
            with path.open("xb") as handle:
                handle.write(original)
            before = path.lstat()
            assert stat.S_ISREG(before.st_mode) and before.st_nlink == 1
            answer = subprocess.run([str(args.reference.resolve()), str(script), str(path)],
                                    text=True, capture_output=True, timeout=10, check=False)
            after = path.lstat()
            assert stat.S_ISREG(after.st_mode) and after.st_ino == before.st_ino and after.st_size == size
            contents = path.read_bytes()
            model = expected(original, page)
            assert answer.returncode == 0 and not answer.stderr
            if model is None:
                assert answer.stdout.startswith("ERR ") and "at least 10 pages" in answer.stdout
                assert contents == original
                normalized = contents
            else:
                assert answer.stdout == "ok\n"
                # These are the only 16 random bytes the Rust layout writes.
                normalized = contents[:1036] + ENTROPY + contents[1052:]
                assert normalized == model
                assert contents[:1036] == model[:1036] and contents[1052:] == model[1052:]
                assert contents[1540:page-10] == original[1540:page-10]
                assert contents[page:] == original[page:]
            rows.append({
                "size": size, "page_size": page, "status": answer.stdout.strip(),
                "input_sha256": hashlib.sha256(original).hexdigest(),
                "normalized_output_sha256": hashlib.sha256(normalized).hexdigest(),
                "expected_sha256": hashlib.sha256(original if model is None else model).hexdigest(),
                "uuid_normalized": model is not None,
                "untouched_bytes_exact": True,
            })
    args.receipt.write_text(json.dumps({"schema":1,"pin":PIN,"rows":rows},indent=2)+"\n")
    print(f"{len(rows)}/{len(rows)} actual owned regular-file oracle rows, no device operations")


if __name__ == "__main__":
    main()
