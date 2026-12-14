type Marker[T] = {name: Str}
type Holder = {m: Marker[Int] = Marker(name: "d")}
let h = Holder()
print $h.m.name
