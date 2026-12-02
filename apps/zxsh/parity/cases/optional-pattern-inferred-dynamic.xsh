pure choose(value) -> Str {
  if let item = value { let payload: Str = item; payload } else { "absent" }
}
let unchecked: Any = "value"
print choose(unchecked)
