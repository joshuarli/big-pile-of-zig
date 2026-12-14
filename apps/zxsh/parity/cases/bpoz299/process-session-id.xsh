let pid = process.current_pid()?
print (process.session_id()? == process.session_id(pid: pid)?)
if let Err(failure) = process.session_id(-5) { print (failure.message) }
if let Err(failure) = process.session_id(2000000000) { print (failure.errno ?? 0) }
