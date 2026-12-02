pure choose(value) -> Str {
  if let item = value {
    let typed: Str = item
    typed
  } else { "absent" }
}
let some: Int? = 7
let _ = choose(some)
