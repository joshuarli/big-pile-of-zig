# Exec format errors preserve the target and stage, not a generic launch status.
for path in [p"./format-a", p"./format-b"] {
  path.write("not an executable format\n")?
  path.chmod(0o700)?
}
let first = run.status ./format-a
let again = run.status ./format-a
let second = run.status ./format-b
let missing = run.status ./not-present
assert first.kind == "exec"
assert first == again
assert first != second
assert first != missing
let planned = process.run(process.command_argv("./format-a", ["different-argv0"]))?
assert planned == first
let piped = run.status /bin/true | run ./format-a
assert piped.kind == "exec"
assert piped != first
print json.encode(first.segments)?
print json.encode(piped.segments)?
