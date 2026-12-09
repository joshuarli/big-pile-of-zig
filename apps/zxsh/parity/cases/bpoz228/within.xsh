proc direct() -> Result[Unit] {
  let _ = within 5s {
    run false
    print "unreachable"
  }
  Ok()
}
proc execute() -> Result[Unit] {
  run false
  Ok()
}
proc forwarded() -> Result[Unit] {
  let _ = within 5s {
    execute()?
    print "unreachable"
  }
  Ok()
}

print (direct() is Err(_))
print (forwarded() is Err(_))
let observed = within 5s { execute() }
match observed {
  Ok(value) => print (value is Err(_))
  Err(_) => print "unreachable"
}
