type Observer = proc(value: Int) [env, error] -> Result[Int, Error]

proc record(value: Int) [env, error] -> Result[Int, Error] { Ok(value + 1) }

proc invoke(action, value: Int) [error] -> Result[Unit, Error] {
  if action != null { let _ = action(value)? }
  Ok()
}

let action: Observer = record
invoke(action, 1)?
