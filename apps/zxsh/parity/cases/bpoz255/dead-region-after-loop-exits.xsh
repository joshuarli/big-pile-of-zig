proc work(stop: Bool) {
  loop {
    if stop {
      break
    } else {
      return
    }
    print "unreachable"
    print "also unreachable"
  }
  print "reachable"
}
