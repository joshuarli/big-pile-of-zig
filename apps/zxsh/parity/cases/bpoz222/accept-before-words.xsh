proc mark() [io] -> Str {
  print "evaluated overlay"
  return "value"
}
var codes = [0]
codes = [256]
let h = spawn run --accept=codes VALUE=${mark()} /bin/echo should-not-launch ?
let _ = wait h?
