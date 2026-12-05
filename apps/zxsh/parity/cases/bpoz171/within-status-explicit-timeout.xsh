let result = within 2s {
  let s = run.status --timeout=30ms sleep 10
  print "continued"
  4
}
print (result is Err(_))
