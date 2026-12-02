pure renamed(source, name) {
  var copy = source
  copy.label = name
  copy
}
let _ = renamed({label: "text"}, 1)
