type Marker[T] = {name: Str}
proc f(m: Marker[Int]) {
  print $m.name
}
f(Marker(name: "d"))
