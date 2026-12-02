pure name(row) { row.name }
pure forwarded(row) { name(row) }
pure nested(row) { row.child.name }
pure append(row, value) {
  var output = row.issues
  output += [value]
  output
}
assert name({name: "first", weight: 1}) == "first"
assert forwarded({name: 2, enabled: true}) == 2
assert nested({child: {name: "nested", weight: 3}}) == "nested"
assert append({issues: [1], label: "numbers"}, 2) == [1, 2]
assert append({issues: ["a"], label: 7}, "b") == ["a", "b"]
print "projected"
