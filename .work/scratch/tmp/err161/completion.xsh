pure wrap(r: Result[Int]) -> Result[Int] {
  match r {
    Ok(n) => Ok(n + 1)
    Err(e) => fail f"bad: {e.message}"
  }
}
pure or_zero(r: Result[Int]) -> Int {
  match r {
    Ok(n) => return n
    Err(_) => 0
  }
}
print (or_zero(wrap(Ok(5))))
let missing: Result[Int] = Err(error.failure("missing"))
print (or_zero(wrap(missing)))
match wrap(missing) {
  Ok(_) => print "unexpected"
  Err(e) => print (e.message)
}
