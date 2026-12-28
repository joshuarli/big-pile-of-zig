#!/usr/bin/env python3
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]
HELPER = REPO / "tests/gates/linux/qualification_image.py"


def write_fake_docker(directory: Path) -> None:
    directory.mkdir()
    script = directory / "docker"
    script.write_text(
        "#!/bin/sh\n"
        "if [ \"$1\" = save ]; then\n"
        "  output=\n"
        "  while [ \"$#\" -gt 0 ]; do\n"
        "    if [ \"$1\" = -o ]; then shift; output=$1; fi\n"
        "    shift\n"
        "  done\n"
        "  printf partial-image > \"$output\"\n"
        "  exit \"${FAKE_DOCKER_STATUS:-0}\"\n"
        "fi\n"
        "if [ \"$1\" = load ]; then\n"
        "  exit 0\n"
        "fi\n"
        "exit 2\n"
    )
    script.chmod(0o755)


def run_helper(mode: str, tar_path: Path, bin_dir: Path, image: str = "image:test", status: str = "0") -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    env["PATH"] = str(bin_dir) + os.pathsep + env.get("PATH", "")
    env["QUALIFICATION_IMAGE_TAR"] = str(tar_path)
    env["BPOZ_LINUX_QUALIFICATION_IMAGE"] = image
    env["FAKE_DOCKER_STATUS"] = status
    return subprocess.run(
        [sys.executable, str(HELPER), mode],
        cwd=REPO,
        env=env,
        text=True,
        capture_output=True,
        check=False,
    )


def require_locked_recipe(recipe: str) -> None:
    # The cache key covers Dockerfile.openssh itself. Keep the complete lock
    # in that file, and require both architecture package sets to agree.
    archs = {"amd64": "x86_64", "arm64": "aarch64"}
    locks: dict[str, set[str]] = {arch: set() for arch in archs}
    stage: str | None = None
    for line in recipe.splitlines():
        if line.startswith("FROM "):
            stage = next((arch for arch in archs if line == "FROM scratch AS apks-" + arch), None)
        elif stage is not None and line.startswith("ADD "):
            match = re.fullmatch(r"ADD --checksum=sha256:([0-9a-f]{64}) (\S+) (/locked/(?:build|qualification)/[^/ ]+\.apk)", line)
            if match is None:
                raise ValueError("invalid package lock entry")
            sha, url, destination = match.groups()
            if destination in locks[stage]:
                raise ValueError("duplicate package lock entry")
            mirror = "https://mirror.17166969.xyz/current/sha256-" + sha + ".apk"
            official = "https://dl-cdn.alpinelinux.org/alpine/v3.24/"
            name = destination.rsplit("/", 1)[-1]
            if url != mirror and url not in {
                official + repo + "/" + archs[stage] + "/" + name
                for repo in ("main", "community")
            }:
                raise ValueError("package lock URL does not match its content or architecture")
            locks[stage].add(destination)
    if locks["amd64"] != locks["arm64"]:
        raise ValueError("architecture package locks differ")
    if sum("/qualification/" in path for path in locks["amd64"]) != 41 or sum("/build/" in path for path in locks["amd64"]) != 2:
        raise ValueError("qualification package closure changed without review")
    changes = [line.strip() for line in recipe.splitlines() if not line.startswith("#") and re.search(r"\bapk\b.*\b(?:add|del)\b", line)]
    if len(changes) != 2 or not all(line.startswith("apk --no-network --no-cache --repositories-file /dev/null ") for line in changes):
        raise ValueError("package mutation must use only the locked local inputs")
    if recipe.count("RUN --network=none --mount=from=apks,") != 2:
        raise ValueError("package installation must be network isolated")


def test_locked_recipe() -> None:
    recipe = (REPO / "tests/peers/ssh/Dockerfile.openssh").read_text()
    require_locked_recipe(recipe)
    first = next(line for line in recipe.splitlines() if line.startswith("ADD --checksum=") and "/locked/" in line)
    for bad in (
        recipe.replace(first + "\n", "", 1),
        recipe.replace(first, first.replace("--checksum=sha256:", "--checksum=sha256:bad"), 1),
        recipe.replace("RUN --network=none --mount=from=apks,", "RUN --mount=from=apks,", 1),
        recipe.replace("apk --no-network --no-cache --repositories-file /dev/null add", "apk add", 1),
        recipe.replace("apk --no-network --no-cache --repositories-file /dev/null del", "apk del", 1),
    ):
        try:
            require_locked_recipe(bad)
        except ValueError:
            pass
        else:
            raise AssertionError("a broken qualification package lock was accepted")



def test_locked_installer(root: Path) -> None:
    recipe = (REPO / "tests/peers/ssh/Dockerfile.openssh").read_text()
    script = recipe.split("COPY <<'APKS' /install-apks\n", 1)[1].split("\nAPKS\n", 1)[0]
    installer = root / "install-apks.sh"
    installer.write_text(script)
    apk = root / "bin" / "apk"
    apk.write_text(
        "#!/bin/sh\n"
        "case \" $* \" in\n"
        "  *' info -v ') cat \"$APK_STATE\" ;;\n"
        "  *' add '*)\n"
        "    for file do case \"$file\" in *.apk)\n"
        "      name=${file##*/}; printf '%s\\n' \"${name%.apk}\" >> \"$APK_STATE\";; esac; done\n"
        "    case \"${APK_FAULT:-}\" in\n"
        "      extra) echo extra-1 >> \"$APK_STATE\";;\n"
        "      missing) printf 'base-1\\n' > \"$APK_STATE\";;\n"
        "      removed) printf 'package-1-r0\\n' > \"$APK_STATE\";;\n"
        "    esac ;;\n"
        "  *) exit 3;;\n"
        "esac\n"
    )
    apk.chmod(0o755)
    state = root / "apk-state"
    package = root / "package-1-r0.apk"
    package.touch()
    for fault in ("", "extra", "missing", "removed"):
        state.write_text("base-1\n")
        env = os.environ.copy()
        env["PATH"] = str(root / "bin") + os.pathsep + env.get("PATH", "")
        env["APK_STATE"] = str(state)
        env["APK_FAULT"] = fault
        result = subprocess.run(["sh", str(installer), str(package)], env=env, capture_output=True)
        if (result.returncode == 0) != (not fault):
            raise AssertionError("package transaction check failed its control: " + fault)


def main() -> None:
    test_locked_recipe()
    scratch = REPO / ".work" / "tmp"
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="qualification-image-test.", dir=scratch) as temporary:
        root = Path(temporary)
        bin_dir = root / "bin"
        write_fake_docker(bin_dir)
        test_locked_installer(root)
        tar_path = root / "image.tar"

        result = run_helper("save", tar_path, bin_dir)
        if result.returncode != 0 or tar_path.read_bytes() != b"partial-image":
            raise AssertionError("successful save did not install the complete tar: " + result.stdout + result.stderr)
        if list(root.glob("image.tar.tmp.*")):
            raise AssertionError("successful save left a temporary tar behind")

        result = run_helper("load", tar_path, bin_dir)
        if result.returncode != 0:
            raise AssertionError("existing tar did not load: " + result.stdout + result.stderr)

        failed_path = root / "failed.tar"
        result = run_helper("save", failed_path, bin_dir, status="1")
        if result.returncode == 0:
            raise AssertionError("failed docker save unexpectedly succeeded")
        if failed_path.exists() or list(root.glob("failed.tar.tmp.*")):
            raise AssertionError("failed docker save left a final or temporary tar behind")

        missing_path = root / "missing.tar"
        result = run_helper("load", missing_path, bin_dir)
        if result.returncode == 0 or "missing cached image tar" not in result.stderr:
            raise AssertionError("missing tar did not fail with the expected diagnostic: " + result.stdout + result.stderr)

    print("test-qualification-image: complete saves install atomically, loads work, and failed saves leave no tar; package locks and exact set controls pass")


if __name__ == "__main__":
    main()
