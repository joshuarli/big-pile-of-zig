let row: Record? = {a: 1}
let fields = row?.keys()
assert fields == ["a"]
pure empty(value: Map[Any]?) -> Bool {
  value?.keys()?.is_empty() ?? false
}
let blank: Map[Any] = {}
assert empty(blank)
assert !empty(null)
