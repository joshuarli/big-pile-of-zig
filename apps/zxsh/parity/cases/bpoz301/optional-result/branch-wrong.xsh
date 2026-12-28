proc wrong(flag: Bool) -> Result[List[Any]]? {
  if flag { Ok("wrong") } else { null }
}
let _ = wrong(true)
