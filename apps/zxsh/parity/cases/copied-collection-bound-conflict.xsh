pure known(value: List[Int]?) -> Bool { value != null }
pure replace(value, replacement) {
  var local = value
  local = replacement
  let _ = known(value)
  local
}
let verified: List[Int]? = replace(null, [2])
assert verified == [2]
let _ = replace(null, ["wrong"])
