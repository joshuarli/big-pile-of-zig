pure f(xs: List[Result[Int]]) -> Int { xs[0]? }
let xs: List[Result[Int]] = [Ok(1)]
assert f(xs) == 1
