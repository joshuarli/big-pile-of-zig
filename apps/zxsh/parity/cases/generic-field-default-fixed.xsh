type Box[T] = {payload: T, id: Int = 7}
type Count = Box[Str]
print ${Count(payload: "s").id}
