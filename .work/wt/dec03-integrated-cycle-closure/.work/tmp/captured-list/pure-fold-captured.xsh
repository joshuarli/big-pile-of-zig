pure collect() -> List[Int] {
  var seen = []
  let _ = [1, 2] |> fold(0) { |acc, item| seen += [item]; acc + item }
  seen
}
assert collect() == [1, 2]
