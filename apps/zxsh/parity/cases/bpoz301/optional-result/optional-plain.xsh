proc wrong(flag: Bool) -> Result[List[Any]]? { if flag { [4] } else { null } }
let _ = wrong(true)
