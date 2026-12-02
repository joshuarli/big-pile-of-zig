pure branch(flag, value: Int) {
  if flag { Ok(value) } else { Err(7) }
}
let outcome = branch(false, 1)
