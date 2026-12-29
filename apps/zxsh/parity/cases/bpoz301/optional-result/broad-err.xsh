proc choose(flag: Bool) -> Result[List[Any]]? {
  if flag { Err("bad") } else { null }
}
let _ = choose(true)
