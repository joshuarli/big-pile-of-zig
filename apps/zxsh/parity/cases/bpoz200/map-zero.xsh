pure f() -> Int { let _ = [7] |> map { |n| if true { return n }; n } |> take(0) |> collect() }
print ${f()}
