pure checked(failure: AssertionError) -> AssertionError { failure }
pure captured() -> Result[Unit, AssertionError] { try { assert false, "private capture" } }
let condition = false
let bare = try { assert condition; let _ = 0 }
let explicit = try { assert condition, "explicit context" }
let chain = try { assert 3 < 2 and 2 < 1; let _ = 0 }
for result in [bare, explicit, chain, captured()] {
  match result {
    Err(failure) => { let nominal = checked(failure); print $nominal.message }
    Ok(_) => print "unexpected"
  }
}
