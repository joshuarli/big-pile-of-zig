type Box[T] = {values: List[T]}
let x = Box(values: [1, 2])
print ${x.values[0]}
