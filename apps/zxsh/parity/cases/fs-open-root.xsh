proc relay(root: FsRoot) -> FsRoot { root }
let handle = relay(fs.open_root(path: p".")?)
let alias: FsRoot = handle
let _ = alias
let failed = fs.open_root(p".zxsh-missing-root-for-parity")
if let Err(problem) = failed {
  print $problem.message
  assert problem.errno == 2
} else { assert false }
