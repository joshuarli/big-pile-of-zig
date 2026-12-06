let a: Any = 1
let b = a?
proc f() -> Any { 1 }
print (f()?.require(Int)?)
let m: Map[Any] = {a: 1}
print (m["a"]?.require(Int)?)
