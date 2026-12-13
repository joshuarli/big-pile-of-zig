let pid = process.current_pid()?
if let Ok(sid) = process.new_session() {
  print (sid == pid)
  print (process.session_id()? == sid)
  print (process.group_id()? == sid)
  if let Err(failure) = process.new_session() { print (failure.errno ?? 0) }
} else {
  if let Err(failure) = process.new_session() { print (failure.errno ?? 0) }
}
