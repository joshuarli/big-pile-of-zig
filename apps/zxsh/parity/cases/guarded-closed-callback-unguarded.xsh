type Observer = proc(value: Int) [error] -> Result[Int, Error]

proc record(value: Int) [error] -> Result[Int, Error] { Ok(value + 1) }

proc invoke(action, value: Int) [error] -> Result[Unit, Error] {
  let _ = action(value)?
  Ok()
}

let maybe: Observer? = record
invoke(maybe, 2)?
