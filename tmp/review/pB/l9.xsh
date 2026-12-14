let xs = [1, 2]
match xs {
  [1, ..rest] => print ${rest.len()}
  _ => print "other"
}
