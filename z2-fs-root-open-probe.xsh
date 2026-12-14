proc relay(root: FsRoot) -> FsRoot { root }
let root = relay(fs.open_root(path: p".")?)
let _ = root
let failed = fs.open_root(p".work/nonexistent-z2-root")
if let Err(problem) = failed { print $problem.message; assert problem.errno == 2 } else { assert false }
