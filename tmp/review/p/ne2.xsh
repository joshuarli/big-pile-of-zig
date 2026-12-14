pure f(xs: NonEmpty[Int]) -> NonEmpty[Int] { [x for x in xs if x > 100] }
print (f([1, 2]).first())
