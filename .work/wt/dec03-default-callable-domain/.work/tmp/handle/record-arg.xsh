type Shape = { a: Int }
pure get_shape(item: Shape) -> Int { item.a }
pure choose(callback = get_shape) -> Pure { callback }
let f = choose()
let wider = {a: 7, other: "hi"}
print ${f.call(wider).require(Int)?}
