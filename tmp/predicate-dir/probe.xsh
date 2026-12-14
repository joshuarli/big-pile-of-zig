print p"dangling".exists()?
let result = p"file/child".exists()
match result { Err(e) => print $e.message; Ok(v) => print $v }
let other = p"file/child".is_dir()
match other { Err(e) => print $e.message; Ok(v) => print $v }
