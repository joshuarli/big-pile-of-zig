let value = retry [] { 4 }?
print $value

error Fault = failed(message: Str)
pure attempt(fails: Bool) -> Result[Int, Fault] {
  if fails { return Err(Fault.failed(message: "stopped")) }
  Ok(7)
}
pure complete(fails: Bool) -> Result[Int, Fault] {
  let value = retry [] { attempt(fails)? }?
  Ok(value + 1)
}

let expected: Result[Int, Fault] = Err(Fault.failed(message: "stopped"))
assert complete(true) == expected
print (complete(false)?)

pure unit() -> Result[Unit, Fault] { Ok() }
retry [] { unit()? }?
print "done"
