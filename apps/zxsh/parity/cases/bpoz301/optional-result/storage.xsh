proc identity(value: Result[List[Any]]?) -> Result[List[Any]]? { value }
proc report(value: Result[List[Any]]?) [io,error] {
  let result: Result[List[Any]] = value ?? Ok([])
  print ${result?.len()}
}
let a: Result[List[Any]]? = Ok([11])
report(a)
var b: Result[List[Any]]? = null
b = Ok([11])
report(b)
report(identity(Ok([11])))
type Holder = {value: Result[List[Any]]?}
let c: Holder = {value: Ok([11])}
report(c.value)
var d: Holder = {value: null}
d.value = Ok([11])
report(d.value)
