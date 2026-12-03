proc okay(x: Int) [io] -> Int { print $x; x }
let r = Ok(1)
let v = match r { Err(_) => okay(8), Ok(x) => { let n = okay(x); n } }
print $v
