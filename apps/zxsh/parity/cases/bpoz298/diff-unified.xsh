p"a.txt".write("alpha\nbeta\ngamma\ndelta\nepsilon\nzeta\neta\ntheta\n")
p"b.txt".write("alpha\nBETA\ngamma\ndelta\nepsilon\nzeta\neta\ntheta\niota\n")
p"c.txt".write("no newline")
p"d.txt".write("no newline\nmore")
p"same.txt".write("alpha\nbeta\ngamma\ndelta\nepsilon\nzeta\neta\ntheta\n")
p"empty.txt".write("")
for pair in [[p"a.txt", p"b.txt"], [p"a.txt", p"same.txt"], [p"c.txt", p"d.txt"], [p"empty.txt", p"c.txt"], [p"d.txt", p"empty.txt"]] {
  for context in [0, 1, 3] {
    let d = diff.unified(pair[0], pair[1], context:)?
    print f"== {pair[0]} {pair[1]} {context}: files {d.files} hunks {d.hunks}"
    io.write_stdout(d.text)
  }
}
let defaulted = diff.unified(p"a.txt", p"b.txt")?
io.write_stdout(defaulted.text)
let nested = fs.tempdir()?.host_path()?
fp"{nested}/x".write("1\n")
io.write_stdout(diff.unified(fp"{nested}/x", p"a.txt", context: 0)?.text)
match diff.unified(p"a.txt", p"b.txt", context: -1) {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message}"
}
match diff.unified(p"missing.txt", p"b.txt") {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message}"
}
p"bad.txt".write(b"\xff\n")
match diff.unified(p"bad.txt", p"b.txt") {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message}"
}
test.error_kind(diff.unified(p"a.txt", p"b.txt", context: -1), "diff")
test.error_kind(diff.unified(p"missing.txt", p"b.txt"), "diff-read")
test.error_kind(diff.unified(p"bad.txt", p"b.txt"), "diff-read")
let info: DiffResult = diff.unified(p"a.txt", p"a.txt")?
print f"{info.files} {info.hunks} [{info.text}]"
