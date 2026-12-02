pure known(value: UInt?) -> Bool { value != null }
proc change(value, replacement: Int) [error] {
  var local = value
  local = replacement
  let _ = known(value)
  local
}
let result = change(null, 2)?
print ${result ?? 0}
let _ = change(null, -1)?
