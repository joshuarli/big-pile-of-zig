proc f(xs: List[Int]) -> Int {
  var end = null
  var count = 0
  for x in xs {
    if end != null {
      let limit = end
      if x >= limit { count += 1 }
    }
    end = x + 1
  }
  count
}
print (f([1, 2, 5, 3]))
