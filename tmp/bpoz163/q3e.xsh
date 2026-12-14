type Box[T] = {name: Str, xs: List[T]}
proc f(m: Box[Int] = Box(name: "d", xs: [])) {
  print $m.name
}
f()
