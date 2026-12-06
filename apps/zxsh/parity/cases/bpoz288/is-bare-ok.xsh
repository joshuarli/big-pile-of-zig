proc f() -> Result[Unit] {
  let _ = Path("/nonexistent/x").read_text()?
  Ok()
}
let u = f()
let v = Ok()
print "${u is Ok} ${v is Ok} ${! (u is Ok)}"
let w = [Ok(), f()]
print "${[x for x in w if x is Ok].len()}"
