proc finish(plan: Command) [process, error] -> Result[Int] {
  let status = process.run(plan)?
  status.exit_code()
}
let command = process.command_argv(p"/bin/sleep", ["sleep", "1"], timeout: 50ms)
let outcome = finish(command)
print ${outcome is Err(is Timeout)}
