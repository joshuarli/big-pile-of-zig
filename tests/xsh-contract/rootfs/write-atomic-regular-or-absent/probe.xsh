let root = fs.tempdir()?
let base = root.host_path()?
fp"{base}/outside".write("outside")
fp"{base}/link".symlink(to: p"outside")
root.mkdir(p"dir")
root.write_atomic(p"file", "one", replace: "regular_or_absent")
root.write_atomic(p"file", "two", mode: 0o640, replace: "regular_or_absent")
var file_text = root.read_text(p"file")?
let outside_text = fp"{base}/outside".read_text()?
var link_state = "accepted"
match root.write_atomic(p"link", "new", replace: "regular_or_absent") {
  Ok(_) => link_state = "accepted"
  Err(_) => link_state = "refused"
}
var dir_state = "accepted"
match root.write_atomic(p"dir", "new", replace: "regular_or_absent") {
  Ok(_) => dir_state = "accepted"
  Err(_) => dir_state = "refused"
}
var entries = fs.children(base)? |> count()
p"effects/observed.txt".write(f"{file_text}\n{outside_text}\n{link_state}\n{dir_state}\n{entries}\n")
print $file_text
print $link_state
print $dir_state
print $entries
