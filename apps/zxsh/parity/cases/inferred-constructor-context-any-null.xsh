type Box[T] = {value: T}
let dynamic: Box[Any] = Box(value: 7)
let nothing: Box[Null] = Box(value: null)
print ${dynamic.value.require(Int)?}
print ${nothing.value == null}
