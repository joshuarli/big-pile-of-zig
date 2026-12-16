pure f(value: Int) -> Int { value }
proc apply(f: Pure) [] { let _ = [1] |> map { |item| f(item) } }
