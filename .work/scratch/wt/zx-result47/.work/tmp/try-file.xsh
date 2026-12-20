let root = fs.tempdir()?
let path = root.host_path()?
let file = fp"{path}/bad"
file.write(b"line\n\xff")?
let failure = try { file.lines()? |> collect() }
assert failure is Err(_)
