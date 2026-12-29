
proc pretyped(flag: Bool) -> Result[List[Any]]? {
  if flag { let items: List[Any] = [8]; Ok(items) } else { null }
}
let value = pretyped(true)
let result: Result[List[Any]] = value ?? Ok([])
print ${result?.len()}
print ${pretyped(false) == null}
