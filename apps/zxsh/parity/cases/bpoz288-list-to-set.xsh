let nums = [3, 1, 3].to_set()
assert nums.to_list() == [1, 3]
type Row = {name: Str, tags: List[Str]}
let row = Row(name: "a", tags: ["x", "x", "y"])
assert row.tags.to_set().to_list() == ["x", "y"]
let empty: List[Int] = []
assert empty.to_set().is_empty()
let wanted: Set[Int] = [].to_set()
assert wanted.is_empty()
print "ok"
