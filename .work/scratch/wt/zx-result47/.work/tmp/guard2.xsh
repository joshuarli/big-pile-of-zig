proc inspect(command: Str) -> Result[Str] {
  let rows = [row for row in run.text /bin/sh -c $command?.lines()]
  assert rows.len() == 1
  Ok((run.text sh -c $command)?[0..1])
}
assert inspect("echo hello")? == "h"
assert inspect("exit 3") is Err(_)
