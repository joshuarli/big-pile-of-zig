type Marker[T] = {name: Str}
pure label(m: Marker[Int] = Marker(name: "hi")) -> Str { m.name }
print (label())
