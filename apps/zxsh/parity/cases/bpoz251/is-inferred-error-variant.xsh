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
show([f(0) is Err(.Missing {..}), f(1) is Err(.Missing {..}), f(2) is Err(.Missing {..})])
show([f(0) is Err(.Bad {..}), f(1) is Err(.Bad {..})])
show([f(0) is Err(E.Missing {..}), f(1) is Err(E.Bad {..})])
show([f(0) is Err(.Missing), f(1) is Err(.Missing), f(1) is Err(.Bad)])
assert f(0) is Err(.Missing {..})
show([f(0) is Err(.Missing {path: "x"}), f(0) is Err(.Missing {path: "y"}), f(0) is Err(.Missing {path: "x", ..})])
