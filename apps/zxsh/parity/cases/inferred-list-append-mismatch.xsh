pure append(items, value) {
  var output = items
  output += [value]
  output
}
let incompatible = append([1], "two")
