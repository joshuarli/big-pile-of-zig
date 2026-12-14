pure copy(root: FsRoot) -> FsRoot { root }
let root = fs.open_root(p".")?
let alias = copy(root)
let _ = alias
