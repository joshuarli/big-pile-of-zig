proc probe() [io] {
  let response = net.request({method: "GET", url: "http://127.0.0.1:1/"})
  print "after"
}
probe()
