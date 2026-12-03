proc source(label: Str, failing: Bool) [io, error] -> Set[Str] {
  defer { print label + "-deferred" }
  print label
  if failing { assert false }
  set.from([label])
}
let _ = source("left", true) | source("right", false)
