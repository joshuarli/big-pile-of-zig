let nofile = process.rlimit("nofile")?
print (nofile.resource) (nofile.soft ?? -1) (nofile.hard ?? -1)
for limit in process.rlimits()? { print (limit.resource) (limit.soft ?? -1) (limit.hard ?? -1) }
for limit in process.rlimits(pid: 0)? { print (limit.resource) }
if let Err(failure) = process.rlimit("bogus") { print (failure.message) }
if let Err(failure) = process.rlimit("cpu", 1) { print (failure.message) }
if let Err(failure) = process.rlimit("cpu", pid: -5) { print (failure.message) }
if let Err(failure) = process.rlimits(1) { print (failure.message) }
if let Err(failure) = process.rlimits(99999999999) { print (failure.message) }
process.set_rlimit("core", soft: 0)?
let core = process.rlimit("core")?
print (core.soft ?? -1) (core.hard ?? -1)
if let Err(failure) = process.set_rlimit("cpu", soft: -1) { print (failure.message) }
if let Err(failure) = process.set_rlimit("cpu", hard: -1) { print (failure.message) }
if let Err(failure) = process.set_rlimit("bogus", 1) { print (failure.message) }
if let Err(failure) = process.set_rlimit("cpu", 1, pid: 1) { print (failure.message) }
process.set_rlimit("nofile", hard: 200)?
let lowered = process.rlimit("nofile")?
print (lowered.soft ?? -1) (lowered.hard ?? -1)
process.set_rlimit("nofile", 50)?
let soft = process.rlimit("nofile")?
print (soft.soft ?? -1) (soft.hard ?? -1)
if let Err(failure) = process.set_rlimit("nofile", soft: 1000) { print (failure.message) }
if let Err(failure) = process.set_rlimit("nofile", hard: 300) { print (failure.message) }
process.set_rlimit("fsize", soft: 4096, hard: null)?
let fsize = process.rlimit("fsize")?
print (fsize.soft ?? -1) (fsize.hard ?? -1)
process.set_rlimit("fsize", null)?
let unlimited = process.rlimit("fsize")?
print (unlimited.soft ?? -1) (unlimited.hard ?? -1)
process.set_rlimit("stack")?
let stack = process.rlimit("stack")?
print (stack.resource) (stack.soft == null)
