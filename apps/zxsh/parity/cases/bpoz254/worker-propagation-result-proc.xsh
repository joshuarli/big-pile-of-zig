proc go() [error] -> Result[Int, Error] {
  let results = [1, 2] |> par-map(jobs: 2) { |n|
    let v = (if n == 2 { "x2" } else { "1" }).parse_int()?
    v * 2
  }
  Ok(results.len())
}
print ${go()?}
