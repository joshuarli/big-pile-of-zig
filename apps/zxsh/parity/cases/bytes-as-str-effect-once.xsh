var calls = 0
proc source() -> Result[Bytes] { calls += 1; b"ok" }
proc main() [error] {
  let value = source()? as Str
  assert value == "ok"
  assert calls == 1
}
