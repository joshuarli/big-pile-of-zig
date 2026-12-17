proc main() [process, error] {
  let files = linux.open_files(1)
  if let Ok(list) = files {
    for file in list {
      print f"{file.fd} {file.path.display()}"
    }
  }
  print "done"
}
