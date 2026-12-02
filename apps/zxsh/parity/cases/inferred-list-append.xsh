pure append(items, value) {
  var output = items
  output += [value]
  output
}
let original = [1]
assert append(original, 2) == [1, 2]
assert original == [1]
assert append(["a"], "b") == ["a", "b"]
print "appended"
