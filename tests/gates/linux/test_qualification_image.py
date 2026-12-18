#!/usr/bin/env python3
import os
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


def main() -> None:
    scratch = REPO / ".work" / "tmp"
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="qualification-image-test.", dir=scratch) as temporary:
        root = Path(temporary)
        bin_dir = root / "bin"
        write_fake_docker(bin_dir)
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

    print("test-qualification-image: complete saves install atomically, loads work, and failed saves leave no tar")


if __name__ == "__main__":
    main()
