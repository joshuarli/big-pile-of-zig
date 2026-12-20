type Box[T] = {value: T}
pure read(m: Box[Int] = Box(value: "bad")) -> Int { m.value }
print (read())
