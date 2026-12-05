let name = b"file"
let h = spawn run true > $name ?
let _ = wait h?
