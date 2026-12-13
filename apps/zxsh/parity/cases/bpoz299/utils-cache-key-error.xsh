proc callback(value: Result[Int]) [io] -> Int {
  print "called"
  1
}
let _ = utils.cache(callback, [Ok(1)])
