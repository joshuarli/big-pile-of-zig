import errno
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import time

binary, mode, *args = sys.argv[1:]
if not Path(binary).is_file():
    sys.exit('xsh-test-helper is missing')


def call(*words, **options):
    return subprocess.run(
        (binary, mode, *words), capture_output=True, timeout=8, **options,
    )


def report(result):
    print(result.returncode, flush=True)
    sys.stdout.buffer.write(result.stdout)
    sys.stderr.buffer.write(result.stderr)


def wait_for(path):
    deadline = time.monotonic() + 5
    while not path.exists():
        if time.monotonic() >= deadline:
            raise TimeoutError(path)
        time.sleep(0.01)


if args:
    report(call(*args))
elif mode == 'completion-output':
    report(call('7', '8195'))
elif mode == 'bytes-echo':
    report(call('stderr', input=b'\x00\xffabc\r\n'))
elif mode == 'bytes-prefix':
    report(call('3', input=b'\x00\xffabcd'))
    report(call('10', input=b'short'))
elif mode == 'bytes-sink-marker':
    report(call('marker', input=b'\x00\xffabc\n'))
elif mode == 'delayed-marker':
    report(call('marker', '10'))
elif mode == 'show-argv':
    report(call(b'', b'a\xff\x00'.rstrip(b'\x00'), 'é'))
elif mode == 'show-fds':
    with socket.socket(socket.AF_UNIX) as descriptor:
        report(call(pass_fds=(descriptor.fileno(),)))
elif mode == 'session':
    result = call(start_new_session=True)
    pid, sid = map(int, result.stdout.split())
    assert pid > 0 and pid == sid
    print(result.returncode, 'session leader')
elif mode == 'self-signal':
    report(call('TERM', 'marker'))
elif mode in ('signal-parent-after', 'signal-parent-then-sleep', 'signal-parent-sequence'):
    caught = []
    signal.signal(signal.SIGUSR1, lambda number, _: caught.append(number))
    signal.signal(signal.SIGUSR2, lambda number, _: caught.append(number))
    words = ('USR1', '30', 'SIGUSR2', '30') if mode == 'signal-parent-sequence' else ('USR1', '30')
    report(call(*words))
    print(*(signal.Signals(number).name for number in caught))
elif mode == 'fifo-write-acked':
    os.mkfifo('pipe')
    Path('input').write_bytes(b'\x00\xffabc\n')
    reader = os.open('pipe', os.O_RDONLY | os.O_NONBLOCK)
    try:
        with subprocess.Popen((binary, mode, 'pipe', 'input', '2', '1'),
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE) as child:
            try:
                data = bytearray()
                deadline = time.monotonic() + 5
                while len(data) != 6:
                    if time.monotonic() >= deadline:
                        raise TimeoutError('reading FIFO')
                    try:
                        data.extend(os.read(reader, 2))
                    except BlockingIOError as error:
                        if error.errno != errno.EAGAIN:
                            raise
                    time.sleep(0.01)
                out, err = child.communicate(timeout=2)
                report(subprocess.CompletedProcess(child.args, child.returncode, out + data, err))
            finally:
                if child.poll() is None:
                    child.kill()
    finally:
        os.close(reader)
        Path('pipe').unlink()
elif mode in ('ready-sleep', 'trap-and-wait', 'group-leak', 'fork-new-session-leak'):
    ready = Path('ready')
    operands = {
        'ready-sleep': ('ready',),
        'trap-and-wait': ('ready', 'caught', 'USR1'),
        'group-leak': ('ready', 'leak'),
        'fork-new-session-leak': ('ready', 'leak'),
    }[mode]
    with subprocess.Popen((binary, mode, *operands), start_new_session=True) as child:
        try:
            wait_for(ready)
            if mode == 'trap-and-wait':
                child.send_signal(signal.SIGUSR1)
                print(child.wait(timeout=3))
            elif mode != 'ready-sleep':
                wait_for(Path('leak'))
        finally:
            if mode == 'fork-new-session-leak' and ready.is_file():
                os.kill(int(ready.read_text()), signal.SIGKILL)
                ready.write_bytes(b'ready')
            if child.poll() is None:
                os.killpg(child.pid, signal.SIGKILL)
            if mode != 'trap-and-wait':
                print(child.wait(timeout=3))
else:
    report(call())
