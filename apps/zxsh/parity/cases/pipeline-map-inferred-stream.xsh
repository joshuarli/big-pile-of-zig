var closed = 0
stream values(value) { defer { closed += 1 }; yield value; yield value }
proc first(value) { values(value) |> map { |item| item } |> take(1) }
assert first(7)? == [7]
assert first("kept")? == ["kept"]
assert closed == 2
