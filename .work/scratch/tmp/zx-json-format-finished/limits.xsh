const RESOURCES = ["as", "core", "cpu", "data", "fsize", "locks", "memlock", "msgqueue", "nice", "nofile", "nproc", "rss", "rtprio", "rttime", "sigpending", "stack"]
proc wait_for_sleep(pid: Int) [fs, time, error] {
  for _ in range(500) {
    if let Ok(stat) = fp"/proc/{pid}/stat".read_text() {
      return when stat.starts_with(f"{pid} (sleep) S ")
    }

    time.sleep(10ms)
  }

  assert false, f"sleep process {pid} did not finish starting"
}

# Gives a process limits that are the same on every host, using only values
# below the current ones so that no privilege is needed: 100 + position for the
# soft limit, 200 + position for the hard limit. NICE and RTPRIO start at 0
# for ordinary processes and cannot be raised, so they are left as they are.
proc fix_limits(pid: Int) [fs, time, process, error] -> Result[Bool] {
  wait_for_sleep(pid)

  var at = 0

  for name in RESOURCES {
    if name != "nice" and name != "rtprio" {
      print $name
      process.set_rlimit(name, soft: 100 + at, hard: 200 + at, pid:)
    }

    at += 1
  }

  Ok(true)
}
let handle = spawn run sleep 60 ?
defer handle.cancel(signal: "KILL", kill_after: 0ms)
print (fix_limits(handle.pid)?)
