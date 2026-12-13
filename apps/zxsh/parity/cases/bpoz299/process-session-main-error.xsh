proc main(...argv: List[Str]) {
  if argv.is_empty() { return }
  let executable = p"./bpoz299-missing-program".resolve() ?? { |failure| return Err(failure) }
  let command = process.command_argv(executable, [executable], new_session: true, detach: false)
  let status = process.run(command)?
  print (status.exited_with(0))
  exit 0
}
