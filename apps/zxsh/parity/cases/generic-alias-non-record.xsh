error Trouble = Missing(reason: Str)
type Outcome[T] = Result[T, Trouble]
type Items[T] = List[T]
type Keyed[T] = Map[Str, T]
type Maybe[T] = T?
nominal type Brand = {value: Int}
type Tagged[T] = Brand
pure inferred() -> Outcome[Int] { Err(.Missing("inferred")) }
let words: Items[Str] = ["x", "y"]
let counts: Keyed[Int] = {x: 1}
let absent: Maybe[Int] = null
let tag: Tagged[Str] = Brand(value: 4)
let again: Tagged[Int] = tag
match inferred() { Err(Trouble.Missing {reason}) => print $reason; else => print "unexpected" }
print ${words.len() + counts["x"] + (absent ?? 8) + again.value}
