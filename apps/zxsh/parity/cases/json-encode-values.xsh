enum Mode: Str { Ready = "ready" }
let fields = {z: Ready, a: [true, false], n: null}
print (json.encode(fields)?)
print (json.encode(value: fields, pretty: true)?)
print (json.encode([1.0, -0.0, 0.00001, 0.000001, 1000000000000000.0, 10000000000000000.0])?)
print (json.encode("é\n\r\t\u{b}\"\\")?)
let entries: Map[Str, Int] = map.empty()
print (json.encode(entries.set("z", 2).set("a", 1))?)
