type MaybeList = Result[List[Any]]?
proc produce() -> MaybeList { Ok([11]) }
let result: Result[List[Any]] = produce() ?? Ok([])
print ${result?.len()}
let stored: MaybeList = Ok([7])
let stored_result: Result[List[Any]] = stored ?? Ok([])
print ${stored_result?.len()}
