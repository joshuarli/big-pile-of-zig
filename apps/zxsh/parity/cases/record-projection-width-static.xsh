type Wide = {a: Int, z: Bool}
type Visible = {z: Bool}
let wide = Wide(7, true)
let visible: Visible = wide
let hidden = visible.a
