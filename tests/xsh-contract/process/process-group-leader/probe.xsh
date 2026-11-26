let handle = spawn run sleep 30 ?
let pgid = process.group_id(handle.pid)?
print f"leader={pgid == handle.pid}"
let same_session = process.session_id(handle.pid)? == process.session_id()?
print f"session={same_session}"
process.kill_group(handle.pid, "0")
print "group-signalled"
process.kill_group(handle.pid)
let status = wait handle?
print f"signaled={status.signaled()}"
