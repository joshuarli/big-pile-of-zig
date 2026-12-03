proc climb(n: Int) [error] -> Result[Int] {
  if n > 0 {
    return Ok(climb(n - 1)? + 1)
  }
  fail "bottom reached" when n < 0
  Ok(0)
}

proc run_all() [error, io] {
  ctx "climbing" {
    print f"{climb(20000)?}"
    let _ = climb(-1)?
  }
}

run_all()
