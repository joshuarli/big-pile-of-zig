error Failure = Bad
pure choose(flag: Bool, value) { return Err(Failure.Bad()) when flag; value }
pure choose_list(flag: Bool, value) { return Err(Failure.Bad()) when flag; [value] }
pure choose_field(flag: Bool, value) { return Err(Failure.Bad()) when flag; value.x }
assert choose(false, 7) == Ok(7)
assert choose(true, 7) is Err(_)
assert choose_list(false, 7) == Ok([7])
assert choose_list(true, 7) is Err(_)
assert choose_field(false, {x: 7}) == Ok(7)
assert choose_field(true, {x: 7}) is Err(_)
