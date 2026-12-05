let _ = loop {
  let child = spawn run /usr/bin/true ?
  break [wait child, wait child]
}
