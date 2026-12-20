proc put(file: Path, text: Str) [fs] {
  guard let _ = file.write_atomic(text) else { return }
}
tempdir dir {
  put(fp"{dir}/missing/file", "x")
  put(fp"{dir}/file", "y")
  print fp"{dir}/file".read_text()?
}?
