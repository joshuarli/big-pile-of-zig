pure down(n: Int) -> Int {
  return down(n + 1) + 1
}
print "start"
let x = down(0)
