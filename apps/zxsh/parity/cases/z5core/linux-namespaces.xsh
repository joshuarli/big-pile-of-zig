# Namespace listing: shape, ordering and pid selection.
let all = linux.namespaces(null)?
let kinds = ["mnt", "uts", "ipc", "net", "pid", "user", "cgroup", "time"]
var ordered = true
var previous = 0
for entry in all {
  if entry.ns < previous { ordered = false }
  previous = entry.ns
  assert entry.type in kinds
  assert entry.nprocs >= 1
  assert f"{entry.path}".starts_with("/proc/")
}
print "ordered $ordered"
print "nonempty ${! all.is_empty()}"
print "unknown ${linux.namespaces(-5)?.len()}"
