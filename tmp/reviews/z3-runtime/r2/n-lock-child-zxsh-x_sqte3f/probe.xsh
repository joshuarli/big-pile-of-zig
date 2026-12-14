proc scoped() [fs, error] -> Result[Unit] {
  let held = fs.lock(p"lock", nonblocking: true)?
  print $held.path
}
scoped()?
let s = run.status /usr/bin/lockf -t 0 lock /usr/bin/true
print $s
