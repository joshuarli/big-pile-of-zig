let host = system.hostname()?
print (host == system.uname()?.nodename)
let memory = system.memory()?
print (memory.total > 0) (memory.available >= 0 and memory.available <= memory.total) (memory.free >= 0 and memory.free <= memory.total) (memory.swap_total >= 0) (memory.swap_free >= 0 and memory.swap_free <= memory.swap_total)
let release = system.os_release()?
print (release.name) (release.id) (release.pretty_name == "macOS " + release.version) (release.version == release.version_id)
let units = system.execution_units()?
print (units.page_size_bytes) (units.clock_ticks_per_second)
let cores = cpu.count()
print (cores > 0)
let boot = time.boottime()?
print (boot > 0)
let later = time.boottime()?
print (later >= boot)
print (time.clock_resolution()?)
for seconds in [-5, 0, 7, 59, 60, 61, 3599, 3600, 3661, 86399, 86400, 90061, 8640000, 864000000] {
  let text = time.duration_compact(seconds)
  print "[${text}]"
}
