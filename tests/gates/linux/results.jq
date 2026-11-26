{
  revision: $revision,
  host: $host,
  target: $target,
  compiler: $compiler,
  execution: $execution,
  capabilities: $capabilities,
  counts: {
    native: ([.[] | select(.execution == "native")] | length),
    emulated: ([.[] | select(.execution == "emulated")] | length),
    cross_compiled: ([.[] | select(.execution == "cross-compiled")] | length),
    pass: ([.[] | select(.status == "pass")] | length),
    fail: ([.[] | select(.status == "fail")] | length),
    skip: ([.[] | select(.status == "skip")] | length),
    unavailable: ([.[] | select(.status == "unavailable")] | length)
  },
  profiles: .
}
