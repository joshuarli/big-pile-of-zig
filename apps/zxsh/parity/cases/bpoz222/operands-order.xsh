proc mark(label: Str, value: Str) [io] -> Str {
  print $label
  return value
}
proc policy() [io] -> List[Int] {
  print "accept"
  return [0]
}
proc limit() [io] -> Duration {
  print "timeout"
  return 10s
}
let h = spawn run --accept=policy() --timeout=limit() VALUE=${mark("overlay", "value")} ${mark("target", "true")} ${mark("arg-before", "one")} > ${mark("redirect", "out")} ${mark("arg-after", "two")} ?
let _ = wait h?
