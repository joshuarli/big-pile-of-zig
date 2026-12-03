type Row = {name: Str, size: Int}
let rows: List[Row] = [{name: "a", size: 2}, {name: "b/c", size: 4}, {name: "a", size: 1}]
assert (rows |> map .size + 1) == [3, 5, 2]
assert (rows |> where .size > 1 |> map .name) == ["a", "b/c"]
assert (rows |> map { .name }) == ["a", "b/c", "a"]
assert (rows |> flat-map .name.split("/")) == ["a", "b", "c", "a"]
assert rows |> any .size == 1
assert rows |> all .size > 0
assert (rows |> map { if .size < 2 { "small" } else { .name } }) == ["a", "b/c", "small"]
assert (rows |> map { |outer| [1, 2] |> map . + outer.size }) == [[3, 4], [5, 6], [2, 3]]
pure twice(value: Int) -> Int { value * 2 }
assert ([1, 2] |> map twice(.)) == [2, 4]
assert (["alpha", "beta"] |> where .starts_with("a")) == ["alpha"]
