proc witness() [io] {
  var key = "a"
  let found = key in {a: if true { key = "b"; 1 } else { 0 }}
  print $found $key
}
witness()
