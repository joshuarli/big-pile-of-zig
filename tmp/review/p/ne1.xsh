pure f(xs: NonEmpty[Int]) -> NonEmpty[Int] { [x * 2 for x in xs] }
print (f([1, 2]).first())
