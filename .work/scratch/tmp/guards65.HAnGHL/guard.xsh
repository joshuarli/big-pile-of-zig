proc prep(directory: Path) [fs, error] {
  guard let _ = directory.mkdir() else { |problem| fail f"oops: {problem.message}" }
  return
}
prep(p"new")?
print "ok"
