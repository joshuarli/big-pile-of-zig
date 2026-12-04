let absent = p"missing-file".exists()
let directory = p".".is_dir()
let missing = p"missing-file".is_dir()
match absent { Ok(value) => print $value; Err(_) => assert false }
match directory { Ok(value) => print $value; Err(_) => assert false }
match missing { Err(problem) => print problem.message.ends_with("No such file or directory (os error 2)"); else => assert false }
p"file".write("data")?
let invalid = p"file/child".exists()
match invalid { Err(problem) => print problem.message.ends_with("Not a directory (os error 20)"); else => assert false }
