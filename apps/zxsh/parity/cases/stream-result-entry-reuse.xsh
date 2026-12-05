var closed = 0
stream values() [] -> Stream[Int] { defer { closed += 1 }; yield 1; yield 2 }
pure collect_values(source) { source |> collect }
let wrapped: Result[Stream[Int]] = Ok(values())
let unused: Result[Stream[Int]] = Ok(values())
assert collect_values(wrapped) == [1, 2]
assert closed == 1
assert collect_values(wrapped) == []
print "twice"
