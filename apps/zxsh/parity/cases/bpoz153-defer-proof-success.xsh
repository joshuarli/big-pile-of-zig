let value: Str? = "ready"
let available = value != null
guard available else { exit 1 }
defer {
  let checked: Str = value
  print $checked
}
