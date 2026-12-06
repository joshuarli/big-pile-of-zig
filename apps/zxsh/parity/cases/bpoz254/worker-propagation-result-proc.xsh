proc go() [error] -> Result[Int, Error] {
  let results = [1, 2] |> par-map(jobs: 2) { |n|
    let v = f"x{n}".parse_int()?
    v * 2
  }
  Ok(results.len())
}
print ${go()?}
