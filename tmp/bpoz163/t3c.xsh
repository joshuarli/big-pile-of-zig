type Box[T] = {value: T}
proc f(m: Box[Int] = Box(value: 1)) {
  print ${m.value}
}
f()
