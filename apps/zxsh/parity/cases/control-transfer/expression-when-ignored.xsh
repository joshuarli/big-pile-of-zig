pure next(count: Int) -> Int {
  count + 1
}

let ready = true
next(1) when ready
print "done"
