let schema = {root: {kind: "Path", exists: true, file: true}}
let r = cli.parse(["--root", ""], schema)
match r {
  Err(e) => print (e.message)
  Ok(_) => print "unexpected"
}
assert cli.parse(["--root", "."], {root: {kind: "Path", dir: true}}) is Ok(_)
assert cli.parse(["--root", "."], schema) is Err(_)
