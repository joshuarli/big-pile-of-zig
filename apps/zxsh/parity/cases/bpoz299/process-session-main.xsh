proc main(...argv: List[Str]) {
  if argv.is_empty() { return }
  let executable = p"/bin/sh".resolve() ?? { |failure| return Err(failure) }
  let command = process.command_argv(executable, ["sh", "-c", "exit 4"], new_session: true, detach: false)
  let status = process.run(command)?
  print (status.exited_with(4))
  exit 0
}
