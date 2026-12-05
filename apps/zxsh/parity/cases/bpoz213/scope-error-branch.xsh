proc consume(value: Int) [io] -> Unit { print $value }
proc report(row) {
  let directory = row.directory
  if directory == null {
    consume(1)
  } else {
    cd (p"absent") { consume(2) }
  }
}
let missing: Path? = p"absent"
let absent: Path? = null
assert report({directory: absent}) is Ok(_)
assert report({directory: missing}) is Err(_)
