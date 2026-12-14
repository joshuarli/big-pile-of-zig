pure f() -> Int {
  let counts = [1] |> fold(map.empty()) { |acc, item| acc }
  counts.len()
}
print ${f()}
