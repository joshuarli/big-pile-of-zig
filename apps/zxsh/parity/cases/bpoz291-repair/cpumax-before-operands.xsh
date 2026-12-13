proc mark(label: Str, value: Str) [io] -> Str {
  print $label
  return value
}
proc invalid_cpu_max() [io] -> Int {
  print "cpu"
  return 0
}
run.capture --text --cpumax=invalid_cpu_max() CPU_ORDER=${mark("cpu-env", "ready")} ${mark("cpu-target", "true")}
