type Marker[T] = {name: Str}
pure f(m: Marker[Int] = Marker(name: "d")) -> Str { m.name }
let s = f()
