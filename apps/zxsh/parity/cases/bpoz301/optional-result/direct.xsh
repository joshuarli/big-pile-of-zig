proc direct() -> Result[List[Any]]? { Ok([11]) }
let result: Result[List[Any]] = direct() ?? Ok([])
print ${result?.len()}
