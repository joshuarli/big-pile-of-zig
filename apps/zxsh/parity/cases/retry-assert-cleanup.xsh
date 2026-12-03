var events: List[Str] = []
proc attempt(flag: Bool) -> Result[Int, Error] {
  let result: Result[Int, Error] = retry [] {
    defer { events += ["closed"] }
    assert flag
    42
  }
  result
}
match attempt(false) { Err(_) => print "failed"; else => assert false }
match attempt(true) { Ok(value) => print $value; Err(_) => assert false }
print events.join(",")
