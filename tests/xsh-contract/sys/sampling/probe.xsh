let marker = "not-run: Linux-only observation normalized"
if system.uname()?.sysname == "Linux" {
  let s = linux.sample(proc_root: p"inputs")?
  assert s.uptime_ms == 123450
  assert s.cpu.user == 100 and s.cpu.steal == 8
  assert s.memory.total == 1048576
  assert s.disks.len() == 2
  assert s.processes.len() == 1
  let p = s.processes[0]
  assert p.pid == 123 and p.command == "worker ) with spaces"
  assert p.argv == "worker argument"
  assert p.tty == "pts/5"
  print $marker
} else {
  print $marker
}
