#!/usr/bin/env python3
import os
import signal
import subprocess
import sys
from pathlib import Path

received_signal: int | None = None


class StopSignal(Exception):
    pass


def stop_handler(signum: int, _frame: object) -> None:
    global received_signal
    received_signal = signum
    raise StopSignal


def install_signal_handlers() -> None:
    for signum in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP, signal.SIGQUIT):
        signal.signal(signum, stop_handler)


def die(message: str) -> ValueError:
    return ValueError("qualification-image: " + message)


def run_docker(arguments: list[str]) -> int:
    process = subprocess.Popen(arguments)
    try:
        return process.wait()
    except BaseException:
        if process.poll() is None:
            process.terminate()
        process.wait()
        raise


def fsync_file(path: Path) -> None:
    descriptor = os.open(path, os.O_RDONLY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def fsync_directory(path: Path) -> None:
    flags = os.O_RDONLY
    if hasattr(os, "O_DIRECTORY"):
        flags |= os.O_DIRECTORY
    descriptor = os.open(path, flags)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def load_image(tar_path: Path) -> int:
    if not tar_path.is_file():
        raise die("missing cached image tar: " + str(tar_path))
    return run_docker(["docker", "load", "-i", str(tar_path)])


def save_image(tar_path: Path, image: str) -> int:
    temporary = tar_path.with_name(tar_path.name + ".tmp." + str(os.getpid()))
    try:
        status = run_docker(["docker", "save", "-o", str(temporary), image])
        if status != 0:
            return status
        if not temporary.is_file() or temporary.stat().st_size == 0:
            raise die("docker save produced an empty image tar: " + str(temporary))
        fsync_file(temporary)
        os.replace(temporary, tar_path)
        fsync_directory(tar_path.parent)
        return 0
    finally:
        try:
            temporary.unlink()
        except FileNotFoundError:
            pass


def main(argv: list[str]) -> int:
    if len(argv) != 2 or argv[1] not in ("load", "save"):
        print("usage: " + argv[0] + " load|save", file=sys.stderr)
        return 2
    tar_value = os.environ.get("QUALIFICATION_IMAGE_TAR", "")
    image = os.environ.get("BPOZ_LINUX_QUALIFICATION_IMAGE", "")
    if not tar_value:
        print("qualification-image: QUALIFICATION_IMAGE_TAR is not set", file=sys.stderr)
        return 1
    if argv[1] == "save" and not image:
        print("qualification-image: BPOZ_LINUX_QUALIFICATION_IMAGE is not set", file=sys.stderr)
        return 1
    tar_path = Path(tar_value)
    try:
        if argv[1] == "load":
            return load_image(tar_path)
        return save_image(tar_path, image)
    except ValueError as error:
        print(str(error), file=sys.stderr)
        return 1


if __name__ == "__main__":
    install_signal_handlers()
    try:
        raise SystemExit(main(sys.argv))
    except StopSignal:
        if received_signal is None:
            raise
        signal.signal(received_signal, signal.SIG_DFL)
        os.kill(os.getpid(), received_signal)
        os.pause()
        raise
