proc mark(label: Str, value: Str) [io] -> Str {
  print $label
  return value
}
proc timeout(label: Str) [io] -> Duration {
  print $label
  return 1s
}
let plain = run.status --timeout=timeout("plain-timeout") PLAIN_ORDER=${mark("plain-env", "ready")} ${mark("plain-target", "true")} ${mark("plain-argument", "ignored")}
assert plain.exited_with(0)
let child = spawn run --timeout=timeout("spawn-timeout") SPAWN_ORDER=${mark("spawn-env", "ready")} ${mark("spawn-target", "true")} ${mark("spawn-argument", "ignored")} ?
let statuses = wait [child]?
assert statuses[0].exit_code()? == 0
