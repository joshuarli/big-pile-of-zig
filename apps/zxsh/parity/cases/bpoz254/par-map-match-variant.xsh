error E = Busy(code: Int) | Other
proc f(n: Int) -> Result[Int, E] {
  if n == 1 { return Err(.Busy(code: 1)) }
  if n == 2 { return Err(.Other()) }
  Ok(n)
}
let codes = [0, 1, 2] |> par-map(jobs: 2) { |index|
  match f(index) {
    Ok(result) => result,
    Err(.Busy {..}) => 10,
    Err(_) => -1,
  }
}
print ${codes.len()} ${codes[1]}
