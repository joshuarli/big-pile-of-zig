let value = Ok(1)
let mixed = match value { Ok(payload) => payload, Err(_) => "wrong" }
print $mixed
