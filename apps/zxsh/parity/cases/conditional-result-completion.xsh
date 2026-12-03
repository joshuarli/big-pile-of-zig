error CombineError = Stop(item: Int)
type Person = { name: Str, age: Int? }
pure combine(acc: Int, item: Int) -> Result[Int, CombineError] {
  if item == 2 { Err(CombineError.Stop(item)) } else { acc + item }
}
pure reversed(acc: Int, item: Int) -> Result[Int, CombineError] {
  if item != 2 { acc + item } else { Err(CombineError.Stop(item)) }
}
pure broad(acc: Int, item: Int) -> Result[Int] {
  if item == 2 {
    Err(CombineError.Stop(item))
  } else if item > 0 {
    acc + item
  } else {
    acc
  }
}
pure existing(failed: Result[Int, CombineError], bad: Bool) -> Result[Int, CombineError] {
  if bad { failed } else { 7 }
}
pure nested(bad: Bool) -> Result[Result[Int, CombineError], CombineError] {
  if bad { Err(CombineError.Stop(2)) } else { Ok(Ok(7)) }
}
pure nothing() -> Unit {}
pure widened(flag: Bool) -> Result[Any] {
  if flag { nothing() } else { 7 }
}
pure person(flag: Bool) -> Result[Person, CombineError] {
  if flag { Err(CombineError.Stop(2)) } else { {name: "Ada", age: null} }
}
assert combine(3, 1)? == 4
assert (combine(3, 2) ?? 99) == 99
assert reversed(3, 1)? == 4
assert (reversed(3, 2) ?? 99) == 99
assert broad(3, 1)? == 4
assert (broad(3, 2) ?? 99) == 99
assert broad(3, 0)? == 3
let failed: Result[Int, CombineError] = Err(CombineError.Stop(2))
assert existing(failed, false)? == 7
assert (existing(failed, true) ?? 99) == 99
let inner = nested(false)?
assert inner? == 7
let _ = widened(true)?
assert person(false)?.age == null
