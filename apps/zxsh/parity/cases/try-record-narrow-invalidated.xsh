type R = {value: Str}
var item: R? = R(value: "yes")
let result: Result[Str] = try {
  assert item != null
  item = null
  item.value
}
let _ = result
