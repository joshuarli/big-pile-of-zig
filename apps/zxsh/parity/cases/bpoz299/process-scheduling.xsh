proc report(label: Str, outcome: Result[Unit]) {
  match outcome {
    Ok(_) => print (label) "ok"
    Err(failure) => print (label) (failure.message)
  }
}
if let Err(failure) = process.affinity() { print "affinity" (failure.message) }
if let Err(failure) = process.affinity(pid: -1) { print "affinity -1" (failure.message) }
if let Err(failure) = process.affinity(4294967296) { print "affinity big" (failure.message) }
report("set_affinity", process.set_affinity(0, [0, 1]))
report("set_affinity neg", process.set_affinity(0, [0, -1]))
report("set_affinity huge", process.set_affinity(0, [1048576]))
report("set_affinity range", process.set_affinity(4294967296, [0]))
report("set_affinity empty", process.set_affinity(0, []))
if let Err(failure) = process.scheduler() { print "scheduler" (failure.message) }
if let Err(failure) = process.scheduler(pid: 99999999999) { print "scheduler big" (failure.message) }
report("set_scheduler", process.set_scheduler(0, "other"))
report("set_scheduler bad", process.set_scheduler(0, "bogus"))
report("set_scheduler prio", process.set_scheduler(0, "fifo", 4294967296))
report("set_scheduler neg time", process.set_scheduler(0, "other", runtime_ns: -1))
report("set_scheduler period", process.set_scheduler(0, "other", period_ns: -5))
report("set_scheduler deadline", process.set_scheduler(0, "deadline", 0, true, 1000, 2000, 3000))
report("set_scheduler deadline esrch", process.set_scheduler(-1, "deadline"))
report("set_scheduler timed", process.set_scheduler(0, "batch", reset_on_fork: true, deadline_ns: 5))
for policy in ["other", "fifo", "rr", "batch", "idle", "deadline", "ext", "nope"] {
  if let Err(failure) = process.scheduler_priorities(policy) { print (policy) (failure.message) }
}
if let Err(failure) = process.io_priority() { print "io" (failure.message) }
if let Err(failure) = process.io_priority(0, "user") { print "io user" (failure.message) }
if let Err(failure) = process.io_priority(-1, "user") { print "io user neg" (failure.message) }
if let Err(failure) = process.io_priority(4294967295, "user") { print "io user max" (failure.message) }
if let Err(failure) = process.io_priority(which: "group") { print "io group" (failure.message) }
if let Err(failure) = process.io_priority(0, "planet") { print "io planet" (failure.message) }
if let Err(failure) = process.io_priority(99999999999) { print "io big" (failure.message) }
report("set_io", process.set_io_priority(0, "idle"))
report("set_io class", process.set_io_priority(0, "fast"))
report("set_io level", process.set_io_priority(0, "best-effort", 8192))
report("set_io level neg", process.set_io_priority(0, "best-effort", -1))
report("set_io which", process.set_io_priority(0, "idle", which: "galaxy"))
report("set_io which first", process.set_io_priority(99999999999, "fast", which: "galaxy"))
report("set_io user", process.set_io_priority(-3, "idle", 0, "user"))
