let root = fs.tempdir()?.host_path()?
let absent = fp"{root}/absent"
for mode in [-1, 0o10000] {
  match absent.write("text", mode:) {
    Ok(_) => print "ok"
    Err(e) => print f"err {e.message.replace(f"{root}", with: "ROOT")}"
  }
}
print (absent.exists()?)
let kept = fp"{root}/kept"
kept.write("kept\n")
match kept.write("lost", mode: 0o10000) {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message.replace(f"{root}", with: "ROOT")}"
}
print (kept.read_text()?)
match fp"{root}/missing/file".write("text", mode: 0o600) {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message.replace(f"{root}", with: "ROOT")}"
}
test.error_kind(kept.write("lost", mode: 0o10000), "fs-chmod")
test.error_kind(fp"{root}/missing/file".write("text", mode: 0o600), "fs-write")
print "done"
