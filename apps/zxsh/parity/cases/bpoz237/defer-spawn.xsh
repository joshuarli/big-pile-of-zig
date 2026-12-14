defer {
  let child = spawn run /bin/echo cleanup ?
  let _ = wait child?
}
print "body"
