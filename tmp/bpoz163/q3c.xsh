type Box[T] = {name: Str, value: T?}
proc f(m: Box[Int] = Box(name: "d", value: null)) {
  print $m.name
}
f()
