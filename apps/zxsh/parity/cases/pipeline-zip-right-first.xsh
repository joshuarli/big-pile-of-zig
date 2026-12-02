var events = ""
stream left() { defer { events += "L" }; events += "l"; yield 1; events += "u"; yield 2 }
stream right() { defer { events += "R" }; events += "r"; yield "right" }
let rows = left() |> zip(other: right())
assert rows == [{left: 1, right: "right"}]
assert events == "rRlL"
let pairs = set.from(["b", "b", "a"]) |> zip([1, 2])
assert pairs == [{left: "a", right: 1}, {left: "b", right: 2}]
