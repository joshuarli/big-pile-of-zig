proc pair(callback, value) [io, error] { callback(value); 1 }
pure ignore(value) -> Unit { let _ = value }
print pair(ignore, "text")?
