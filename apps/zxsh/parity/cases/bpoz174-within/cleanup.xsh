proc nap() [time, error] -> Result[Int] {
  defer { print "callee" }
  time.sleep(2s)
  1
}
let result = within 50ms {
  defer { time.sleep(90ms)
    print "defer"
  }
  errdefer { print "errdefer" }
  nap()?
}
print (result is Err(_))
