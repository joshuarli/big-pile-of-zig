proc prep(directory: Path) [fs, error] {
  guard let _ = directory.mkdir() else { |problem| fail f"oops: {problem.message}" }
  Ok(())
}
prep(p"new")?
print "ok"
