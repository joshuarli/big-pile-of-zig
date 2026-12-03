type Box[T] = {values: Map[T]}
let x = Box(values: {["a"]: 1})
print ${x.values.len()}
