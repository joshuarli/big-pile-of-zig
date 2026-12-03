type Wide = {a: Int, z: Bool}
type Visible = {z: Bool}
let wide = Wide(7, true)
let visible: Visible = wide
let wrong: Str = visible.get("a")?.require()?
print $wrong
