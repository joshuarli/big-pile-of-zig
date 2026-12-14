pure branch(flag, value: Int) { if flag { Ok(value) } else { Err("declined") } }
let outcome = branch(false, 1)
