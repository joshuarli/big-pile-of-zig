
proc optional_list(flag: Bool) -> Result[List[Any]]? {
  if flag { return Ok([13]) }
  return null
}

let value = optional_list(true)
let result: Result[List[Any]] = value ?? Ok([])
print ${result?.len()}
let missing = optional_list(false)
print ${missing == null}
