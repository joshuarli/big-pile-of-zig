pure parse(text: Str) -> Result[Int, Error] {
  text.parse_int()
}
pure total(xs: List[Int]) -> Int {
  let results = xs |> par-map(jobs: 2) { |n|
    let v = parse(f"{n}")?
    v * 2
  }
  results.len()
}
print ${total([1, 2])}
