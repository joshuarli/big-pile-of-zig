pure capture(value: Bytes) -> Result[Str, Str] {
  let result = try { value as Str }
  Ok(result ?? "invalid")
}
let good = capture(b"ok")
let bad = capture(b"\xff")
match good { Ok(value) => assert value == "ok"; Err(_) => assert false }
match bad { Ok(value) => assert value == "invalid"; Err(_) => assert false }
