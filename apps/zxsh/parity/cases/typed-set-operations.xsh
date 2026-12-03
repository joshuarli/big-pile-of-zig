const TYPES = set.from(["file", "dir", "dir"])
const ZERO: Set[UInt] = set.from([0])
pure includes(kind: Str, extra: Set[Str]) -> Bool { kind in TYPES | extra }

let empty: Set[Str] = set.empty() | set.empty()
assert includes("file", empty)
assert includes("link", set.from(["link"]))
assert "dir" not in TYPES - set.from(["dir"])
assert set.from([1, 2]) | set.from([2, 3]) & set.from([3]) == set.from([1, 2, 3])
assert set.from([1KiB, 2KiB]) & set.from([2KiB, 3KiB]) == set.from([2KiB])
assert set.from([true, false, true]) | set.from([false]) == set.from([false, true])
assert set.from([b"b", b"a", b"a"]) & set.from([b"a", b"c"]) == set.from([b"a"])
assert set.from([p"/a", p"/b"]) | set.from([p"/b", p"/c"]) == set.from([p"/a", p"/b", p"/c"])
assert set.from([2s, 1s, 1s]) - set.from([2s]) == set.from([1s])
let zero: Set[UInt] = set.from([0])
assert ZERO == zero
let recovered = try { set.from([1]) | set.from([2]) }
assert recovered? == set.from([1, 2])
