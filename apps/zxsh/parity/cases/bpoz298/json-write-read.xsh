let empty: List[Int] = []
let mixed = json.decode("[1, 2.5, \"x\\n\\u0001\\u007f\\u00e9\\\"\\\\/\", null, true, false, -0.0, 1e20, 1.5e-7, 100.0, 9223372036854775807]")?
json.write(p"a.json", {b: 1, a: mixed, e: {}, l: empty, f: -0.0, g: 1.0e20, h: 1.5e-7, i: 100.0})?
print (p"a.json".read_text()?)
json.write(p"b.json", {b: 1, a: mixed, e: {}, nested: {z: [{}], y: [empty]}}, pretty: true)?
print (p"b.json".read_text()?)
json.write(p"c.json", ["one", "two"], false)?
print (p"c.json".read_text()?)
let back = json.read(p"a.json")?
print (json.encode(back)?)
let pretty = json.read(p"b.json")?
print (json.encode(pretty, pretty: true)?)
p"d.json".write("  [1, 2]\n\n")
print (json.encode(json.read(p"d.json")?)?)
json.write(p"a.json", "replaced")?
print (p"a.json".read_text()?)
