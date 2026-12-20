for name in ["sh", "-sh", "chosen", "bash", "/bin/sh"] {
  let out = fp".work/tmp/argv0-out"
  let err = fp".work/tmp/argv0-err"
  let plan = process.command_argv(p"/bin/sh", [name, "-c", "printf '%s' \"$0\""], p".", {}, b"", out, err)
  let status = process.run(plan)?
  print f"{name}: status={status.exit_code() ?? 99} out={out.read_text() ?? \"<err>\"} err={err.read_text() ?? \"<err>\"}"
}
