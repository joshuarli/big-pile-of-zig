env ({BPOZ292_VALUE: "outer"}) {
  let command = process.command_argv(p"/bin/sh", ["ignored", "-c", "printf '%s:%s\\n' \"$BPOZ292_VALUE\" \"$BPOZ292_EXTRA\""], env: {BPOZ292_VALUE: "inner", BPOZ292_EXTRA: "present"})
  unix.exec(command)?
}
