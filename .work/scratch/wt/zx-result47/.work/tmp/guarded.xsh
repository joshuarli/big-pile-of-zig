proc inspect(command: Str) -> Result[Str] {
  let rows = [row for row in run.text sh -c $command?.lines()]
  Ok((run.text sh -c $command)?[0..1])
}
assert inspect("echo hello")? == "h"
assert inspect("exit 3") is Err(_)
