let values = set.from(["beta", "alpha", "beta"])
let added = values.add(item: "gamma")
let duplicate = added.add("gamma")
let removed = duplicate.remove(item: "alpha")
assert values.to_list() == ["alpha", "beta"]
assert removed.to_list() == ["beta", "gamma"]
assert removed.remove("missing") == removed
assert values.len() == 2
assert !values.is_empty()
let no_items: Set[Int] = set.empty()
assert no_items.add(4).remove(4).is_empty()
let unsigned: Set[UInt] = set.from([3])
let expected: List[UInt] = [2, 3]
assert unsigned.add(2).to_list() == expected
assert unsigned.remove(3).is_empty()
let byte_items = set.from([b"b", b"a"]).add(b"c")
assert byte_items.to_list() == [b"a", b"b", b"c"]
let flags = set.from([true]).add(false)
assert flags.to_list() == [false, true]
let paths = set.from([p"/b"]).add(p"/a")
assert paths.to_list() == [p"/a", p"/b"]
let durations = set.from([2s]).add(1s)
assert durations.to_list() == [1s, 2s]
print "ok"
