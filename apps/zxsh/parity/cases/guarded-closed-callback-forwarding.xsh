type Obs = proc(value: Int) [error] -> Result[Int, Error]
proc rec(value: Int) [error] -> Result[Int, Error] { print f"rec {value}"; Ok(value + 10) }
proc invoke(action, value: Int) -> Result[Unit, Error] {
  if action != null { let _ = action(value)? }
  Ok()
}
proc relay(action, value: Int) -> Result[Unit, Error] { invoke(action, value) }
proc relay2(action, value: Int) -> Result[Unit, Error] { relay(action, value) }
proc quiet() [] -> Result[Unit, Error] { relay2(null, 0) }
proc main() [error, io] -> Result[Unit] {
  let a: Obs = rec
  let p: Obs? = a
  let m: Obs? = null
  relay2(a, 1)?
  relay2(p, 2)?
  relay2(m, 3)?
  relay2(null, 4)?
  relay2(rec, 5)?
  quiet()?
  print "done"
  Ok()
}
main()?
