for signal in process.signals() {
  print (signal.number) (signal.name)
}
let own_group = process.group_id()?
print (own_group > 0)
print (process.group_id(pid: 0)? == own_group)
for pid in [-1, 4294967296, 999999] {
  if let Err(failure) = process.group_id(pid: pid) { print (failure.message) }
}
let base = process.priority()?
process.set_priority(pid: 0, value: base, which: "process")?
if let Err(failure) = process.set_priority(0, 4294967296) { print (failure.message) }
if let Err(failure) = process.set_priority(-1, base) { print (failure.message) }
print (base == process.priority(0, "process")?)
print (process.priority(pid: 0, which: "group")? <= 20)
print (process.priority(pid: 0, which: "user")? <= 20)
for which in ["bogus", ""] {
  if let Err(failure) = process.priority(which: which) { print (failure.message) }
}
for pid in [-3, 999999] {
  if let Err(failure) = process.priority(pid: pid) { print (failure.message) }
}
if let Err(failure) = process.priority(pid: -1, which: "user") { print (failure.message) }
if let Err(failure) = process.priority(pid: 4294967295, which: "user") { print (failure.message) }
print (process.nice(0)? == base)
print (process.nice(2)? == base + 2)
if let Err(failure) = process.nice(4294967296) { print (failure.message) }
if let Err(failure) = process.nice(-5) { print (failure.message) }
io.write_stderr_bytes(b"raw\xff\x00tail\n")?
io.write_stderr_bytes(b"")?
print "done"
