pure f() -> Int { let _ = [7] |> map { |n| return n } |> collect() }
print ${f()}
