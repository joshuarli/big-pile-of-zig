stream numbers() -> Stream[Int] {
  errdefer { print "stream error" }
  defer { print "stream defer" }
  yield 1
  yield 2
}

errdefer { print "script error" }
let firsts = numbers() |> take(1) |> collect()
print firsts.len()
