"""Check exact two-lane compatibility subset; not full qualification."""
import collections
import json
import pathlib
import sys

LANES = ("test-unit-utf", "test-unit-ziglint")


def read(path, arm, nonce, revision):
    data = json.loads(pathlib.Path(path).read_bytes())
    assert data["schema"] == "bpoz.linux.test-execution.v1"
    assert data["revision"] == revision
    assert data["target"] == "x86_64-linux-musl"
    assert data["profile"] == f"zig18-compat-{arm}"
    assert data["invocation"] == f"{nonce}-{arm}"
    assert tuple(row["name"] for row in data["lanes"]) == LANES
    runs = data["runs"]
    assert runs and [row["id"] for row in runs] == list(range(len(runs)))
    for run in runs:
        assert run["kind"] in ("test", "driver", "command")
        assert run["cached"] is False
        assert run["disposition"] == "accepted"
        assert isinstance(run["name"], str) and run["name"]
    seen = set()
    shape = {}
    for lane in data["lanes"]:
        ids = lane["runs"]
        assert ids and len(ids) == len(set(ids))
        assert all(type(i) is int and 0 <= i < len(runs) for i in ids)
        seen.update(ids)
        kinds = collections.Counter(runs[i]["kind"] for i in ids)
        assert kinds["test"] > 0
        shape[lane["name"]] = kinds
        print(f"{arm} {lane['name']}: {len(ids)} uncached execution nodes {dict(kinds)}")
    assert seen == set(range(len(runs)))
    return shape


def main():
    assert len(sys.argv) == 5
    revision = sys.argv[4]
    assert len(revision) == 40 and all(c in "0123456789abcdef" for c in revision)
    stable = read(sys.argv[1], "stable", sys.argv[3], revision)
    dev = read(sys.argv[2], "dev", sys.argv[3], revision)
    assert stable == dev, (stable, dev)
    print("Both actual native qualification receipts match both original selected lane execution shapes")


if __name__ == "__main__":
    main()
