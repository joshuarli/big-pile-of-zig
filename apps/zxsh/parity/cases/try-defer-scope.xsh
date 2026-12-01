proc choose() [io] -> Int {
  defer { print "cleanup" }
  let result: Result[Int] = try { assert false, "caught"; 3 }
  print "after"
  result ?? 7
}
print ${choose()}
