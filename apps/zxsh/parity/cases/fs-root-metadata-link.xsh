let script = process.script_path()?
let root = fs.open_root(script.parent())?
let entry = root.metadata(path: p"fs-root-metadata-link.xsh")?
assert entry.name == "fs-root-metadata-link.xsh"
assert entry.ext == "xsh"
assert entry.kind == "file"
assert entry.path == p"fs-root-metadata-link.xsh"
assert entry.size > 0
assert entry.modified > 0
assert entry.accessed > 0
assert entry.uid >= 0
assert entry.gid >= 0
assert entry.blocks_512 >= 0
assert entry.mode > 0
let dir = root.metadata(p".")?
assert dir.kind == "dir"
assert dir.name == ""
assert dir.ext == ""
let absent = root.metadata(p".zxsh-missing-root-metadata-file")
if let Err(problem) = absent {
  assert problem.errno == 2
  print $problem.message
} else { assert false }
let not_link = root.readlink_result(p"fs-root-metadata-link.xsh")?
assert not_link.state == "read_failure"
assert not_link.target == null
assert not_link.errno == 22
assert not_link.error_kind == "invalid_input"
let missing_link = root.readlink_result(path: p".zxsh-missing-root-link")?
assert missing_link.state == "absent"
assert missing_link.target == null
assert missing_link.errno == 2
assert missing_link.error_kind == "not_found"
let invalid_link = root.readlink_result(p".")
if let Err(problem) = invalid_link { print $problem.message } else { assert false }
