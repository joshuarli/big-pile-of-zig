let chunks = [b"a" for _ in range(1000)]
assert chunks.len() == 1000
assert bytes.concat(chunks) == bytes.concat([b"a" for _ in range(1000)])
let original = [b"x"]
var copy = original
for _ in range(10) { copy += [b"a"] }
assert original == [b"x"]
assert bytes.concat(copy) == b"xaaaaaaaaaa"
var retained: List[List[Int]] = []
for i in range(4) { retained += [[i]] }
assert retained == [[0], [1], [2], [3]]
