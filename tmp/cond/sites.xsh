error Stop = Bad(message: Str)

proc number(x: Int) [error] -> Result[Int] {
  return Err(Stop.Bad(message: "no number")) when x == 2
  Ok(x)
}

proc ready(x: Int) [error] -> Result[Bool] {
  return Err(Stop.Bad(message: "not ready")) when x == 2
  Ok(true)
}

proc release(x: Int) [error] -> Result[Unit] {
  return Err(Stop.Bad(message: "not released")) when x == 2
  Ok()
}

proc bound(x: Int) [error] -> Result[Int] {
  let value = number(x)?
  Ok(value)
}

proc tail(x: Int) [error] -> Result[Int] {
  number(x)?
}

proc condition(x: Int) [error] -> Result[Int] {
  if ready(x) {
    return Ok(1)
  }
  Ok(0)
}

proc converted(text: Str) [error] -> Result[Int] {
  let value = text as Int
  Ok(value)
}

proc deferred(x: Int) [error] -> Result[Int] {
  defer release(x)
  Ok(x)
}

proc failed(x: Int) [error] -> Result[Int] {
  fail "no value" when x == 2
  Ok(x)
}

proc caller() [error] -> Result[Int] {
  let value = deferred(2)?
  Ok(value)
}

caller()?
