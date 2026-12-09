proc refuse(text: Str) [error] -> Result[Unit, Error] {
  let _ = text.parse_int()?
  Ok()
}
let passed = try {
  refuse("1")
  print "passed"
}
print ${passed is Ok(_)}
let stopped = try {
  refuse("refused")
  print "unreachable"
}
match stopped {
  Ok(_) => print "unexpected"
  Err(error) => print f"stopped {error.message}"
}
proc release(tag: Str) [error] {
  let _ = tag.parse_int()?
}
proc guarded() [error] -> Result[Int] {
  let attempt = try {
    defer release("captured")
    1
  }
  match attempt {
    Ok(value) => print f"ok {value}"
    Err(error) => print f"caught {error.message}"
  }
  Ok(2)
}
print ${guarded()?}
