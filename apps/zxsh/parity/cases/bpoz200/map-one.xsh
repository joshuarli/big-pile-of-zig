pure f() -> Int { let _ = [7] |> map { |n| if true { return n }; n } |> take(1) |> collect() }
print ${f()}
