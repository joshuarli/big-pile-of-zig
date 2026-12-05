let child = spawn run true ?
let other = spawn run sh -c "exit 7" ?
let statuses = wait [other, child]?
print "${statuses[0].shell_code()?} ${statuses[1].shell_code()?}"
let empty = wait []?
assert empty.len() == 0
let duplicate = spawn run true ?
let sibling = spawn run true ?
match wait [duplicate, duplicate, sibling] {
  Ok(_) => assert false
  Err(e) => print $e.message
}
assert wait sibling is Err(_)
