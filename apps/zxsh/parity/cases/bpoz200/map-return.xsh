pure f() -> Int { let _ = [17] |> map { |n| if true { return n }; n } |> collect() }
print ${f()}
