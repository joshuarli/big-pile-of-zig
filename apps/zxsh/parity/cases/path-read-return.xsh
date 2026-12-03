proc load(name: Path) [fs] -> Result[Bytes, Error] { name.read_bytes() }
let file = p"contents"
file.write(b"\x00\xff")?
let first = load(file)
let alias = first
assert alias? == b"\x00\xff"
let missing = load(p"absent")
assert missing is Err(_)
