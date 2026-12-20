proc count() [io] -> Int { print "default"; 9 }
proc descend(n: Int, x = count()) [io] -> Int {
  return x when n == 0
  descend(n - 1)
}
print ${descend(2, 8)}
