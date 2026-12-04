pure reject(value: Str) -> Result[Str, Str] { Err(value) }
proc page(items, marker) {
  if marker != null { let _ = marker.byte_len() }
  reject(items[0])?
}
let present: Str? = "é"
let absent: Str? = null
assert page(["declined"], present) is Err("declined")
assert page(["declined"], absent) is Err("declined")
