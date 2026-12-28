proc wrapped() -> Result[List[Any]]? {
  let ints: List[Int] = [4]
  Ok(ints)
}
let _ = wrapped()
