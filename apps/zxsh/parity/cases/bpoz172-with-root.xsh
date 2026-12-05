proc tail(dir: Path) [fs, error] -> Result[Int] {
  with root = fs.open_root(dir)? { root.read_text(p"note")?.byte_len() }
}
tempdir dir at p"roots" {
  fp"{dir}/inner".mkdir()?
  fp"{dir}/note".write("four")?
  print ${tail(dir)?}
  let outcome = with root = fs.open_root(dir)?, inner = root.open_root(p"inner")? {
    inner.write(p"file", "x")
    inner
  }
  let child = outcome?
  print ${fp"{dir}/inner/file".exists()?}
  match child.exists(p".") {
    Ok(_) => print "open"
    Err(problem) => print $problem.message
  }
  let holder = with _ = fs.open_root(dir)? { 3 }
  print ${holder?}
}
