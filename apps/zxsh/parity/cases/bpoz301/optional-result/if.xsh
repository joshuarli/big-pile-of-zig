
proc note(value: Int) [io] -> Int { print "seen"; value }
proc optional_list(flag: Bool) [io] -> Result[List[Any]]? {
  if flag { Ok([note(7)]) } else { null }
}

let value = optional_list(true)
let result: Result[List[Any]] = value ?? Ok([])
print ${result?.len()}
let missing = optional_list(false)
print ${missing == null}
