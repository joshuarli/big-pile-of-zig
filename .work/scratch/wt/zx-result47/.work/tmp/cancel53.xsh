let marker = Path(args[0])

on USR1 --pre-cancel=0ms [process, time, error] {
  time.sleep(300ms)?
  exit 0
}

let command = process.command_argv("sh", ["sh", "-c", r"trap 'printf forwarded > $1; exit 0' USR1; kill -USR1 $PPID; while :; do sleep 1; done", "sh", marker.display()])
let _ = process.run(command)?
