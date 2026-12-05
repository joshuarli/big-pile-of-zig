let document = json.decode("{\"items\":[null,7],\"name\":\"demo\"}")?
assert json.get(document, ["items", 1], -1) == 7
assert json.get(document, ["items", 0], -1) == null
assert json.get(document, ["items", 9], -1) == -1
assert json.get(document, ["missing"], false) == false
assert json.get(document, ["name", 1], "fallback") == "fallback"
assert json.get(document, [true], "invalid") == "invalid"
assert json.get(document, [-1], "invalid") == "invalid"
assert json.get(document, ["missing"]) is Err(_)
