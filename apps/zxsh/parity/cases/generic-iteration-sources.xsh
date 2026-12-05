pure select(items, flag: Bool) { let _ = flag; items }
pure relay(items) { select(...{flag: true, items: items}) }
stream values() [io] -> Stream[Int] { print "pulled"; yield 7 }
print "created"
for item in relay(values()) { assert item == 7 }
assert [item for item in relay([2, 4])] == [2, 4]
assert [item for item in relay("éx")] == ["é", "x"]
assert [item for item in relay(b"\x01\x02")] == [1, 2]
let indexed = {item: item for item in relay([3, 4])}
assert indexed.get(3)? == 3
for entry in relay({["key"]: 9}) { assert entry.key == "key"; assert entry.value == 9 }
let result: Result[List[Int]] = Ok([5])
for item in relay(result) { assert item == 5 }
print "checked"
