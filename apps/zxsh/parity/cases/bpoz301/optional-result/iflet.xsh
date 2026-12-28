proc choose(flag: Result[Int]) -> Result[List[Any]]? { if let Ok(n) = flag { Ok([n]) } else { null } }
let output: Result[List[Any]] = choose(Ok(5)) ?? Ok([])
print ${output?.len()}
