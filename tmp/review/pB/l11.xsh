let xs = [1, 2]
pure f(v: List[Int]) -> Int { match v { [] => 0, [x, ..rest] => x + rest.len() } }
print ${f(xs)} ${f([])}
