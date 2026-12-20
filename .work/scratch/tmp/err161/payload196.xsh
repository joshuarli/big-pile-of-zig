type Attempt = {detail: Bytes?, commands: List[Str]}
type Cleanup = {resolved: Bool, attempts: List[Attempt]}
error Fault = Failed(message: Str, notes: List[Str], cleanup: Cleanup?)
proc issue() [error] -> Result[Int, Fault] {
  let attempt = Attempt(detail: b"output", commands: ["stop", "remove"])
  let cleanup = Cleanup(resolved: true, attempts: [attempt])
  Err(Fault.Failed("failed", ["urgent"], cleanup))
}
match issue() {
  Ok(value) => print $value
  Err(Fault.Failed {notes, cleanup, ..}) => {
    assert notes == ["urgent"]
    if cleanup != null {
      assert cleanup.attempts[0].detail == b"output"
      print cleanup.attempts[0].commands[1]
    }
  }
}
