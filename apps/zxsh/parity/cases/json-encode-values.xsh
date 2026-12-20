enum Mode: Str { Ready = "ready" }
let fields = {z: Ready, a: [true, false], n: null}
print (json.encode(fields)?)
print (json.encode(value: fields, pretty: true)?)
print (json.encode([1.0, -0.0, 0.00001, 0.000001, 1000000000000000.0, 10000000000000000.0])?)
print (json.encode("é\n\r\t\u{b}\"\\")?)
let entries: Map[Str, Int] = map.empty()
print (json.encode(entries.set("z", 2).set("a", 1))?)
let nested = {z: 1, a: ["é", "😄", "\u{7f}", ",: "], b: {z: 2, a: 1}, c: 3}
print (json.encode(nested, ensure_ascii: true, spaced: true, field_order: ["z", "c", "z"])?)
print (json.encode(entries.set("z", 2).set("a", 1), pretty: true, spaced: true, field_order: ["z"])?)
