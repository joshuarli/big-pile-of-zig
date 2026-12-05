enum State { RangeFailure }
type Bounded = {value: Int?, state: State?, error_kind: Str?, errno: Int?}
pure bounded(raw: Str) -> Bounded {
  if let Ok(number) = raw.parse_int() {
    if number > 10 {
      return {value: null, state: RangeFailure, error_kind: "too_large", errno: null}
    }
    {value: number, state: null, error_kind: null, errno: null}
  } else {
    {value: null, state: RangeFailure, error_kind: "bad_number", errno: null}
  }
}
assert bounded("7").value == 7
assert bounded("7").state == null
assert bounded("11").error_kind == "too_large"
assert bounded("bad").error_kind == "bad_number"
assert bounded("bad").state == RangeFailure

type Wide = {a: Int, z: Bool}
type Visible = {z: Bool}
let left = Wide(7, true)
let right = Wide(9, false)
let projected: Visible = if let Ok(_) = "7".parse_int() { left } else { right }
let hidden: Int = projected.get("a")?.require()?
assert hidden == 7
