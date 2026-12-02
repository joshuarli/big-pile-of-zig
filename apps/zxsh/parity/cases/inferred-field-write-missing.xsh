pure renamed(source, name) {
  var copy = source
  copy.label = name
  copy
}
let _ = renamed({other: 1}, "name")
