type Marker[T] = {name: Str}
proc f(m: Marker[Int] = Marker(name: "d")) {
  print $m.name
}
f(Marker(name: "x"))
