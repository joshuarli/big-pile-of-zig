let plan = process.command_argv("true", ["true", "two words"])
let status = process.run(plan)?
assert status.success
proc finish() {
  defer {
    run false
  }
  exit 5
}
finish()
