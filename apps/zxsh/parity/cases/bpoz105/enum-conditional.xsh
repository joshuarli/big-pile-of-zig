# Origin: a value conditional whose branches are target-typed enum variants,
# as showcase/archive-unpack.xsh:108 picks its archive.Format, in Rust XSH
# 2c92eebef.
proc pick(zip: Bool) -> archive.Format {
  let format: archive.Format = if zip { .Zip } else { .Tar }
  format
}
let a = pick(true)
let b = pick(false)
print f"{a == .Zip} {b == .Tar}"
let c: archive.Collision = if a == .Zip { .Replace } else { .Refuse }
print f"{c == .Replace}"
let d: archive.Format = if b == .Zip { .Zip } else if b == .Cpio { .Tar } else { .Cpio }
print f"{d == .Cpio}"
