error E = Missing(path: Str) | Bad
error Other = Gone
pure f(n: Int) -> Result[Int, E] {
  if n == 0 { return Err(E.Missing(path: "x")) }
  if n == 1 { return Err(E.Bad("b")) }
  Ok(n)
}
proc show(values: List[Bool]) [io] {
  for v in values { print ${v} }
}
proc g() -> Result[Int] { Ok(1) }
show([f(0) is Err(.Gone {..}), g() is Err(.Gone {..}), f(0) is Err(.Missing {nope: 1}), f(0) is Err(.Gone)])
