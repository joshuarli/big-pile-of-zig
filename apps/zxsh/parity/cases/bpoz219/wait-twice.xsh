let child = spawn run true ?
let alias = child
let _ = wait child?
match wait alias {
  Ok(_) => assert false
  Err(e) => print $e.message
}
