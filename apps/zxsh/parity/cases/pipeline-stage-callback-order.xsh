stream numbers() [] -> Stream[Int] {
  print "pipeline-pull-1"
  yield 1
  print "pipeline-pull-2"
  yield 2
}
proc step(label: Str, value: Int) [io] -> Int {
  print f"{label}:{value}"
  return value + 10
}
let values = numbers()
  |> map { |value| step("pipeline-first", value) }
  |> map { |value| step("pipeline-second", value) }
  |> collect()
assert values == [21, 22]
