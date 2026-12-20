##! Completion.
## Runs a command.
export proc run_it(ok: Bool) [process, error] {
  if !ok { run false ? }
  run true ?
}
## Returns plain Unit.
export proc plain() [] -> Unit {}
