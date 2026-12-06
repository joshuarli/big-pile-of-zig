pure f() -> Int { let _ = [7] |> map { |n| if true { return n }; n }; let x = 2 }
print ${f()}
