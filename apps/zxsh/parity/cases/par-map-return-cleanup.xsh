proc choose() [error] -> Str {
  let values = [1, 2] |> par-map(jobs: 2) { |x|
    if x == 1 {
      defer { assert false, "cleanup failed" }
      return "found"
    }
    Ok(x)
  }
  "missing"
}
print ${choose()}
