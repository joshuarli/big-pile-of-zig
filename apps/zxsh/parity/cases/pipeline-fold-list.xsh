pure folded(value) { [value, value] |> fold(value) { |acc, item| item } }
pure reduced(value) { [value, value] |> reduce(...{init: value}) { |acc, item| acc } }
pure counted(value) { [value, value] |> fold(0) { |acc, item| acc + 1 } }
pure empty_fold(value) { [value] |> take(0) |> fold(init: value) { |acc, item| item } }
pure nested_fold(value) { [value] |> fold(value) { |acc, item| [acc, item] |> fold(acc) { |inner, current| current } } }
assert folded(7) == 7
assert folded("kept") == "kept"
assert reduced("kept") == "kept"
assert counted("kept") == 2
assert empty_fold("kept") == "kept"
assert nested_fold(7) == 7
let retained: Result[Int, Str] = Err("data")
assert folded(retained) == retained
