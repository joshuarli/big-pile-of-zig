error E = Busy(code: Int) | Other
proc f(n: Int) -> Result[Int, E] {
  if n == 1 { return Err(.Busy(code: 1)) }
  if n == 2 { return Err(.Other()) }
  Ok(n)
}
let codes = [0, 1, 2] |> map { |index|
  let v = match f(index) {
    Ok(result) => result
    Err(.Busy {..}) => 10
    Err(_) => -1
  }
  v
}
print ${codes[1]} ${codes[2]}
