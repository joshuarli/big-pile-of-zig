type Layout = {root: Path = "/srv", label: Str}
const prefix: Path = "/usr/local"
const roots: List[Path] = ["/a", "/b"]
let layout = Layout(label: "x")
assert layout.root == p"/srv"
assert prefix == p"/usr/local"
assert roots == [p"/a", p"/b"]
