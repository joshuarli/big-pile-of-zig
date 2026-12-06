proc bad() [error] -> Result[Int] {
  error.fail("bad")?
  Ok(1)
}
proc first(x: Result[Int]) [io, error] {
  match x {
    Err(_) => return,
    Ok(_) => {},
  }
  print "first kept going"
}
proc second(x: Result[Int]) [io, error] {
  match x {
    Ok(v) => print f"ok {v}",
    Err(_) => return,
  }
  print "second kept going"
}
first(Ok(1))
first(bad())
second(Ok(2))
second(bad())
