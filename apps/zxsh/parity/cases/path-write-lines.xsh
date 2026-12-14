let root = fs.tempdir()?.host_path()?
let file = fp"{root}/lines"
file.write_lines(["a", "", "β"])?
print (json.encode(file.read_text()?)?)
let empty: List[Str] = []
file.write_lines(empty)?
assert file.read_bytes()? == b""
