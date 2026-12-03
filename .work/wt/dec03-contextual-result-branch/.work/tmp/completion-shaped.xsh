error CombineError = Stop(item: Int)
type Person = { name: Str, age: Int? }
pure person(flag: Bool) -> Result[Person, CombineError] {
  if flag { Err(CombineError.Stop(2)) } else { {name: "Ada", age: null} }
}
pure list(flag: Bool) -> Result[List[Int], CombineError] {
  if flag { Err(CombineError.Stop(2)) } else { [] }
}
pure generic(value, flag: Bool) -> Result[Int, CombineError] {
  if flag { value } else { Err(CombineError.Stop(2)) }
}
assert person(false)?.age == null
assert list(false)?.len() == 0
assert generic(3, true)? == 3
