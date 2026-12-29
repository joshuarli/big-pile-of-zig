let root = fs.tempdir()?
let base = root.host_path()?
let source = fp"{base}/source"
let size = 4194304
let _ = bytes.write_at(source, 0, b"head", create: true)?
let _ = bytes.write_at(source, size - 4, b"tail", create: true)?
let source_ranges = fs.data_ranges(source)?
let kept = fp"{base}/kept"
let report = fs.copy_file(source, kept)?
let ranges = fs.data_ranges(kept)?
let holes_kept = ranges.len() >= 2
let size_ok = fs.stat(kept)?.size == size
let content = kept.read_bytes()? == source.read_bytes()?
let hole_bytes = report.hole_bytes > size / 2
let source_holes = source_ranges.len() >= 2
p"effects/observed.txt".write(f"{source_holes}\n{holes_kept}\n{size_ok}\n{content}\n{hole_bytes}\n")
print $source_holes
print $holes_kept
print $size_ok
print $content
print $hole_bytes
