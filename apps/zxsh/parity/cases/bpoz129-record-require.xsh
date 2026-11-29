type Visible = {path: Path}
type Complete = {hidden: Int, path: Path}
let raw: Any = {path: p".", hidden: 17}
let visible: Visible = raw.require(Visible)?
assert visible.path == p"."
let erased: Any = visible
let complete = erased.require(Complete)?
assert complete.hidden == 17
