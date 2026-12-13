proc accept_option() [io] -> List[Int] {
  print "accept"
  return [0]
}
proc timeout_option() [io] -> Duration {
  print "timeout"
  return 30s
}
proc cpu_option() [io] -> Int {
  print "cpu"
  return 100
}
proc env_value() [io] -> Str {
  print "env"
  return "ready"
}
proc later_argument() [io] -> Str {
  print "argument"
  return "late"
}
proc empty_target() [io] -> List[Str] {
  print "target"
  return []
}
run.capture --text --accept=accept_option() --timeout=timeout_option() --cpumax=cpu_option() XSH_PROCESS_FRAME=${env_value()} @(empty_target()) ${later_argument()}
