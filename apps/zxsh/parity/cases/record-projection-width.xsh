type ProjectionWide = {workers: Int, hidden: Bool}
type ProjectionVisible = {workers: Int}
let wide = ProjectionWide(4, true)
let visible: ProjectionVisible = wide
var field = "workers"
field = "hidden"
let dynamic_hidden: Bool = visible.get(field)?.require()?
let literal_hidden: Bool = visible.get("hidden")?.require()?
assert dynamic_hidden, "dynamic hidden field remains boolean"
assert literal_hidden, "literal hidden field remains boolean"
