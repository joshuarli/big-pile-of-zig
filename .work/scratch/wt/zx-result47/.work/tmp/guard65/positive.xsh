proc make(directory: Path) [fs] -> Bool {
  guard let _ = directory.mkdir() else { |problem| return problem.errno != 17 }
  true
}
proc put(file: Path) [fs] -> Bool {
  guard let _ = (file.write_atomic("safe")) else { |problem| return problem.errno != 2 }
  true
}
proc plain(file: Path) [fs] -> Bool {
  guard let _ = file.write("value") else { |problem| return problem.errno != 2 }
  true
}
proc explicit(file: Path) [fs] -> Bool {
  guard let Ok(_) = file.write_atomic("ok") else { return false }
  true
}
tempdir dir {
  let folder = fp"{dir}/sub"
  let file = fp"{dir}/sub/file"
  assert ! put(file)
  assert ! plain(file)
  assert ! explicit(file)
  assert make(folder)
  assert ! make(folder)
  assert put(file)
  assert file.read_text()? == "safe"
  assert plain(file)
  assert file.read_text()? == "value"
  assert explicit(file)
  assert file.read_text()? == "ok"
}?
print "done"
