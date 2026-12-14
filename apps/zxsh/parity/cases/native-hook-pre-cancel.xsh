on TERM --pre-cancel=600ms [fs, io, time, error] {
  time.sleep(250ms)?
  print p"forwarded".exists()?
  time.sleep(650ms)?
  print p"forwarded".read_text()?
  exit 0
}

let command = process.command_argv("/bin/sh", ["sh", "-c", r"exec 2>/dev/null; trap 'printf forwarded > forwarded; exit 0' TERM; kill -TERM $PPID; while :; do sleep 0.02; done"])
let _ = process.run(command)?
