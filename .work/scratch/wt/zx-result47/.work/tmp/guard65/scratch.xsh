proc prepare_directory(directory: Path, temporary_root: Path) [fs, error] {
  guard let _ = directory.mkdir() else { |problem| fail f"cannot create Python standards scratch path {temporary_root}: {problem.message}" }
  fail f"temporary path is not a regular directory: {directory}" if (directory.is_symlink() ?? false) or !(directory.is_dir() ?? false)
}
tempdir dir {
  prepare_directory(fp"{dir}/sub", dir)?
}?
print "ok"
