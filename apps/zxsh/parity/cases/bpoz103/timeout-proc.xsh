proc slow() {
  run --timeout=200ms sh -c "trap 'echo term > marker' TERM; sleep 30 & wait"
  print "unreachable"
}
slow()
