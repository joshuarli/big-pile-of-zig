let dest = p"target"
dest.write("old")?
let outcome = try {
  atomically replace dest as partial {
    assert !partial.exists()?
  }
}
assert outcome is Err(_)
assert dest.read_text()? == "old"
