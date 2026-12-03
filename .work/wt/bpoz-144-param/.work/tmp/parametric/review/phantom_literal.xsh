type Tag[T] = {name: Str}
type S = Tag[Str]
type I = Tag[Int]
let x: S = {name: "ok"}
let y: I = x
print $y.name
