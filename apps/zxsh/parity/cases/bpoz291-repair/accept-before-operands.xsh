proc mark(label: Str, value: Str) [io] -> Str {
  print $label
  return value
}
proc invalid_accept() [io] -> List[Int] {
  print "accept"
  return [300]
}
run.capture --text --accept=invalid_accept() ACCEPT_ORDER=${mark("accept-env", "ready")} ${mark("accept-target", "true")}
