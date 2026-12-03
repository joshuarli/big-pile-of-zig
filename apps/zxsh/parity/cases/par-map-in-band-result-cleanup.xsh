proc item() [error] -> Result[Int] { Ok(5) }
let results = [1, 2] |> par-map(jobs: 2) { |x|
  if x == 1 {
    defer { assert false, "cleanup" }
  }
  item()
}
print $results.len()
