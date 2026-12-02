stream input() -> Stream[Int] {
  defer { print "closed" }
  yield 1
  yield 2
  print "pulled beyond decision"
  yield 3
}
proc second(value: Int) -> Result[Bool] { print f"test {value}"; value == 2 }
let found = input() |> any { |item| second(item)? }
assert found
let all_met = input() |> all { |item| second(item)? == false }
assert !all_met
let empty: List[Int] = []
let empty_found = empty |> any { |item| second(item)? }
let empty_all = empty |> all { |item| second(item)? }
assert !empty_found
assert empty_all
pure generic_any(value) { [value] |> any { |item| true } }
pure generic_all(value) { [value] |> all { |item| true } }
assert generic_any(7)
assert generic_all("kept")
