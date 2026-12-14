type Marker[T] = {name: Str}
let m: Marker[Int] = Marker(name: "d")
print ${m.name}
