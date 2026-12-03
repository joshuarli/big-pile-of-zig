proc f() [] -> Int {
  let result = retry [0ms] { 8 }
  result ?? 0
}
print (f())
