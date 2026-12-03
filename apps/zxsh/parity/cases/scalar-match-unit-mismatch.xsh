proc bound(x: Int) -> Result[Unit] {
  match x {
    0 => Ok()
    else => { 7 }
  }
}

proc quiet() [] -> Unit {}
let assigned: Result[Unit] = match 0 {
  0 => Ok()
  else => quiet()
}
