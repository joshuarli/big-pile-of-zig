pure branch(flag, value) {
  if flag { Ok(value) } else { Err("declined") }
}
let outcome = branch(false, 1)
