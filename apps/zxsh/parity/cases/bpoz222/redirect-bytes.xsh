let data = b"from bytes\n"
let h = spawn run /bin/cat < $data ?
let _ = wait h?
