type Wide = {a: Int, z: Bool}
type Visible = {z: Bool}
let wide = Wide(7, true)
let visible: Visible? = wide
if let value = visible {
  let hidden: Int = value.get("a")?.require()?
  print $hidden
}
