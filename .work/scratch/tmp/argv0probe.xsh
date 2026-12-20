let pid = process.current_pid()?
for row in process.list()? {
  if row.pid == pid { print $row.argv0 }
}
