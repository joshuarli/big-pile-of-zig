pure sorted(left, right) { [left, right] |> sort }
assert sorted(2, 1) == [1, 2]
assert sorted("b", "a") == ["a", "b"]
assert sorted(true, false) == [false, true]
assert sorted(p"b", p"a") == [p"a", p"b"]
assert sorted({name: "b", nested: {flag: true}}, {name: "a", nested: {flag: false}}) == [{name: "a", nested: {flag: false}}, {name: "b", nested: {flag: true}}]
let source = [1, 3, 2]
let reversed = source |> sort(desc: true)
assert reversed == [3, 2, 1]
assert source == [1, 3, 2]
