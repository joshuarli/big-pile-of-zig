let mixed = json.decode("[1, 2.5, \"x\\n\\u0001\", null, {\"b\": [], \"a\": {}}, -0.0]")?
print (json.encode_lines([{b: 2, a: "x"}, {b: 3, a: "y\ttab"}])?)
print f"[{json.encode_lines([])?}]"
let items = mixed.require(List[Any])?
print (json.encode_lines(items)?)
let words = json.encode_lines(["a", "b"])?
print f"{words.byte_len()}"
let nested = json.encode_lines([[1, 2], [3]])?
print $nested
