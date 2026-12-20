proc probe(plan: Command) [process, error] -> Result[Status, Error] {
  process.run(plan)
}
assert probe(process.command_argv("true", ["true"]))?.ok
