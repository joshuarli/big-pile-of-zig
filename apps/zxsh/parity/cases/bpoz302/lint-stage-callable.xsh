pure increment(value: Int) -> Int { value + 1 }
let values = [1, 2] |> map { |item| increment(item) }
print values.len()
