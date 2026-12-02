pure replace(value, replacement) { var local = value; local = replacement; local }
pure relay(value) { replace(Err("relay"), value) }
pure branch(text: Str?, value: Result[Int, Str]) {
  if text != null { replace(Err("guard"), value) } else { value }
}
let fixed: Result[Int, Str] = Ok(7)
let direct = replace(Err("unused"), fixed)
let named = replace(replacement: fixed, value: Err("unused"))
let nested = replace(replace(Err("first"), Err("second")), fixed)
let forwarded = relay(fixed)
let compared: List[Result[Int, Str]] = [direct, named, nested, forwarded]
assert compared == [fixed, fixed, fixed, fixed]
assert branch("present", fixed) == fixed
assert branch(null, fixed) == fixed
