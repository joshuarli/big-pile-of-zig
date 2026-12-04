pure named_byte(value, index: Int) { value.byte_at(index: index) }
let nullable: List[Int?] = [null, 3]
let mapping: Map[Int?] = {present: null, count: 3}
assert (nullable.get(0) ?? 7) == null
assert (nullable.get(1) ?? 7) == 3
assert (nullable.get(-1) ?? 7) == 7
assert (mapping.get("present") ?? 7) == null
assert (mapping.get("missing") ?? 7) == 7
assert named_byte("é", 1) == 169
assert named_byte(b"a", 1) == null
var values = [3]
let found = values.get({ values = [9]; 0 }) ?? 7
assert found == 3
assert values[0] == 9
var text = "ab"
let byte = text.byte_at(index: { text = "z"; 1 })
assert byte == 98
assert text == "z"
pure lookup(values, index: Int) { values.get(index) }
assert (lookup([3], 0) ?? 7) == 3
assert (lookup([3], 1) ?? 7) == 7
assert (lookup(nullable, 0) ?? 7) == null
pure lookup_key(values, key: Str) { values.get(key) }
assert (lookup_key(mapping, "present") ?? 7) == null
assert (lookup_key(mapping, "missing") ?? 7) == 7
