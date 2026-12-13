let base_path: Path = p"base"
type Paths = {root: Path = base_path, data: Bytes = b"ok"}
let value = Paths()
print $value.root (value.data.utf8()?)
