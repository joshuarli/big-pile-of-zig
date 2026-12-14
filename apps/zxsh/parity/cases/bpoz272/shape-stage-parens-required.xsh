let xs = [1, 2, 3]
print ${(xs |> batch(count: 2)).len()}
let options = {count: 2}
print ${(xs |> batch(...options)).len()}
print ${(xs |> batch(max_argv: true)).len()}
print ${(xs |> shuffle).len()}
