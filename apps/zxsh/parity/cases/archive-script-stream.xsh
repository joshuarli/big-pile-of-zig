# An archive read from what a stream producer of the script yields.
stream pieces(raw: Bytes, size: Int) [io] -> Stream[Bytes] {
  defer { print "closed" }
  var at = 0
  while at < raw.len() {
    yield raw.slice(at, if raw.len() - at < size { raw.len() - at } else { size })
    at += size
  }
}

stream broken(raw: Bytes) [error] -> Stream[Bytes] {
  yield raw.slice(0, 512)
  let _ = Err(error.failure("no more"))?
}

p"tree/sub".mkdir(parents: true)
p"tree/one".write("first\n")
p"tree/sub/two".write("second\n")
archive.create(p"made.tar", p"tree", [p"one", p"sub"], .Tar)
let raw = p"made.tar".read_bytes()?

for entry in archive.list(pieces(raw, 700), .Tar)? { print f"{entry.path} {entry.size ?? 0}" }
let named = pieces(raw, 100000)
print f"{archive.list(source: named, format: .Tar, members: [p"one"])?.collect().len()}"
archive.extract(pieces(raw, 1), p"out", .Tar)
print f"{p"out/sub/two".read_text()?.trim()}"
print f"{archive.extract(pieces(raw, 512), p"small", .Tar, max_output: 600) is Err(.Limit {..})} {p"small".exists()?}"
archive.extract(broken(raw), p"never", .Tar)
