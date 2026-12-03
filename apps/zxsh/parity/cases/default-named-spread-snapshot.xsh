var options = {a: 1}
proc mutate() -> Int { options.a = 9; 2 }
pure f(a: Int, b: Int) -> Int { a * 10 + b }
print ${f(...options, b: mutate())}
print $options.a
