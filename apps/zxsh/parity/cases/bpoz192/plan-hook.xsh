on TERM [io, fs, error] { p"hook-ready".write("ready")?; print "hook"; exit 42 }
defer {
  if !args.is_empty() {
    assert p"plan.stdout".read_text()? == "plan-after-hook\n"
  }
  print "cleanup"
}
let child = r"import os, pathlib, signal; signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGTERM}); os.kill(os.getppid(), signal.SIGTERM); signal.sigwait({signal.SIGTERM}); print('plan-after-hook' if pathlib.Path('hook-ready').is_file() else 'plan-before-hook')"
let plan = if args.is_empty() {
  process.command_argv("python3", ["python3", "-c", child])
} else {
  process.command_argv("python3", ["python3", "-c", child], stdout: p"plan.stdout")
}
let outcome = process.run(plan)?
print "unreachable"
