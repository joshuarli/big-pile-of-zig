
proc optional_list(flag: Bool) -> Result[List[Any]]? {
  match flag { true => Ok([11]), false => null }
}

let value = optional_list(true)
let result: Result[List[Any]] = value ?? Ok([])
print ${result?.len()}
let missing = optional_list(false)
print ${missing == null}
