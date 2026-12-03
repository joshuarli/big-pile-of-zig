type Wide = {a: Int, middle: Str, z: Bool}
type Visible = {z: Bool}
proc make() [] -> Wide { Wide(7, "hidden", true) }
proc get_text() [error] -> Str {
  let visible: Visible = make()
  let copy = visible
  assert copy.z
  let number: Int = copy.get("a")?.require()?
  assert number == 7
  let text: Str = copy.get("middle")?.require()?
  text
}
let result = get_text()
print $result
