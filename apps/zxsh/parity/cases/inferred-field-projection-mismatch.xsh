pure append(row, value) {
  var output = row.issues
  output += [value]
  output
}
let incompatible = append({issues: [1]}, "two")
