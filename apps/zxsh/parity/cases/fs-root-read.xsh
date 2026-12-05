let script = process.script_path()?
let root = fs.open_root(script.parent())?
let max_bytes = 3
let partial = root.read_result(p"fs-root-read.xsh", max_bytes:)?
assert partial.state == "observed"
assert partial.data == b"let"
assert partial.truncated
assert partial.errno == null
assert partial.error_kind == null
let zero = root.read_result(path: p"fs-root-read.xsh", max_bytes: 0)?
assert zero.data == b""
assert zero.truncated
let absent = root.read_result(p".zxsh-missing-root-read-file")?
assert absent.state == "absent"
assert absent.data == null
assert absent.errno == 2
assert absent.error_kind == "not_found"
assert !absent.truncated
let full = root.read_result(p"fs-root-read.xsh")?
assert full.state == "observed"
assert !full.truncated
let invalid = root.read_result(p"fs-root-read.xsh", max_bytes: -1)
if let Err(problem) = invalid { print $problem.message } else { assert false }
