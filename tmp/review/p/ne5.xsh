pure f(xs: NonEmpty[Int]) -> NonEmpty[Int] {
  return [x * 2 for x in xs]
}
print (f([1, 2]).len())
