proc capture(root: Path) [fs, process, env, error] {
  cd (root) {
    env ({LANG: "C"}) { run.capture --text /bin/echo paired }?
  }?
}
let observed = capture(fs.cwd()?)?
print $observed.missing
