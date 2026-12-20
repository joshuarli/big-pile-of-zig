let item = {z: 1, a: ["é", "😄"], b: {z: 2, a: 1}, c: 3}
print (json.encode(item, ensure_ascii: true, spaced: true, field_order: ["z", "c", "z"])?)
let counts: Map[Int] = {x: 1, a: 2}
print (json.encode(counts, pretty: true, spaced: true, field_order: ["x"])?)

