proc make(directory: Path) [fs] -> Int {
  guard let _ = directory.mkdir() else { |problem| return problem.errno ?? -1 }
  0
}
proc put(file: Path) [fs] -> Int {
  guard let _ = file.write_atomic("safe") else { |problem| return problem.errno ?? -1 }
  0
}
proc plain(file: Path) [fs] -> Int {
  guard let _ = file.write("value") else { |problem| return problem.errno ?? -1 }
  0
}
proc explicit(file: Path) [fs] -> Int {
  if let Err(problem) = file.write_atomic("ok") { return problem.errno ?? -1 }
  0
}
tempdir dir {
  let folder = fp"{dir}/sub"
  let file = fp"{dir}/sub/file"
  print (put(file)) (plain(file)) (explicit(file))
  print (make(folder)) (make(folder))
  print (put(file))
  assert file.read_text()? == "safe"
  print (plain(file))
  assert file.read_text()? == "value"
  print (explicit(file))
  assert file.read_text()? == "ok"
  print (make(file))
}?
print "done"
