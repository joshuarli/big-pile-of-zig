proc prepare_directory(directory: Path, temporary_root: Path) [fs, error] {
  guard let _ = directory.mkdir() else { |problem| fail f"cannot create Python standards scratch path {temporary_root}: {problem.message}" }
}
tempdir dir {
  prepare_directory(fp"{dir}/sub", dir)?
}?
print "ok"
