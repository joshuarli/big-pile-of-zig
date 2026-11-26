#!/usr/bin/env python3
"""Turn crash-world directories into the JSON the independent judge reads."""

import json
import os
import stat
import sys


def entries(directory):
    result = []
    for base, dirs, files in os.walk(directory):
        dirs.sort()
        files.sort()
        for name in dirs + files:
            path = os.path.join(base, name)
            rel = os.path.relpath(path, directory)
            if rel == ".":
                continue
            info = os.lstat(path)
            mode = stat.S_IMODE(info.st_mode)
            if stat.S_ISLNK(info.st_mode):
                result.append({"rel": rel, "kind": "symlink",
                               "content": os.readlink(path), "mode": mode})
            elif stat.S_ISDIR(info.st_mode):
                result.append({"rel": rel, "kind": "dir", "content": "", "mode": mode})
            else:
                with open(path, "rb") as stream:
                    content = stream.read().decode("utf-8", "surrogateescape")
                result.append({"rel": rel, "kind": "file", "content": content, "mode": mode})
    result.sort(key=lambda entry: entry["rel"])
    return result


def main():
    if len(sys.argv) != 5:
        print("usage: worlds_json.py PRE POST CAPTURES OUT", file=sys.stderr)
        return 2
    pre_dir, post_dir, captures, out = sys.argv[1:5]
    worlds = []
    for name in sorted(os.listdir(captures)):
        path = os.path.join(captures, name)
        if name.startswith("world-") and os.path.isdir(path):
            worlds.append({"name": name, "entries": entries(path)})
    document = {"pre": entries(pre_dir), "post": entries(post_dir), "worlds": worlds}
    with open(out, "w", encoding="utf-8") as stream:
        json.dump(document, stream)
    return 0


if __name__ == "__main__":
    sys.exit(main())
