error E = Busy(code: Int) | Other
proc f(n: Int) -> Result[Int, E] {
  if n == 1 { return Err(.Busy(code: 1)) }
  Ok(n)
}
let codes = [0, 1] |> par-map(jobs: 2) { |index|
  let r = f(index)
  match r {
    Ok(result) => result,
    Err(_) => -1,
  }
}
print ${codes[1]}
