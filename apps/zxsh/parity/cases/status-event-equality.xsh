# Reaped events retain the child's PID even though waitpid reports no usage.
let command = process.command_argv("/bin/true", ["/bin/true"])
let first = unix.spawn_process_group(command)?
let second = unix.spawn_process_group(command)?
var reaped = unix.reap_child_events()?.collect()
for _ in range(250) {
  if reaped.len() >= 2 { break }
  time.sleep(2ms)?
  reaped = reaped + unix.reap_child_events()?.collect()
}
assert first.pid != second.pid
assert reaped.len() == 2
assert reaped[0].pid != reaped[1].pid
let saved = reaped[0].status
assert saved == reaped[0].status
assert saved != reaped[1].status
let worker_copies = [saved, saved] |> par-map(jobs: 2) { |status| status }
assert worker_copies[0] == saved
assert worker_copies[0] == worker_copies[1]
# Daemon pre-ready exits are intentionally anonymous in the reference.
let early = unix.daemon_start(command, [])?
let other = unix.daemon_start(command, [])?
assert early != null
assert other == early
assert early != saved
print "child-event status identity"
