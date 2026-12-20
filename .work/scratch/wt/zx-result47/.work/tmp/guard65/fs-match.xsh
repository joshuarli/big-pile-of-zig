proc make(directory: Path) [fs] -> Int {
  if let Err(problem) = directory.mkdir() { return problem.errno ?? -1 }
  0
}
proc put(file: Path) [fs] -> Int {
  if let Err(problem) = file.write_atomic("safe") { return problem.errno ?? -1 }
  0
}
proc plain(file: Path) [fs] -> Int {
  if let Err(problem) = file.write("value") { return problem.errno ?? -1 }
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
