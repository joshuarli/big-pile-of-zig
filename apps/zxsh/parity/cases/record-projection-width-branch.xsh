type Wide = {a: Int, z: Bool}
type Visible = {z: Bool}
let left = Wide(7, true)
let right = Wide(9, false)
let visible: Visible = if true { left } else { right }
let hidden: Int = visible.get("a")?.require()?
print $hidden
