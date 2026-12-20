var planned: Set[Int] = set.from([1])
planned = set.from([])
assert planned.len() == 0
let rel: RelPath = "a/b"
let parts: List[Path] = rel.components()
assert parts.len() == 2
assert parts[1] == "b"
