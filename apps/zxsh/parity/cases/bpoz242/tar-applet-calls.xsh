# Origin: the archive calls of core/tar.xsh in Rust XSH 2c92eebef: an
# archive.Compression return annotation, target-typed variants, a named
# collision policy inside a tempdir scope and propagation of decoded bytes
# into an untyped Result.
pure wrapping(name: Str) -> archive.Compression {
  match name {
    "gz" => .Gzip
    "bz2" => .Bzip2
    "xz" => .Xz
    else => .Plain
  }
}

pure detected_format(raw: Bytes) -> Str {
  if raw[..2] == b"\x1f\x8b" { "gz" } else if raw[..3] == b"BZh" { "bz2" } else if raw[..6] == b"\xfd7zXZ\x00" { "xz" } else { "" }
}

proc write_archive(target: Str, data: Bytes, kind: Str) [fs, io, error, process, env] {
  tempdir scratch {
    let raw = fp"{scratch}/archive.tar"
    raw.write(data)
    archive.compress(raw, fp"{target}", format: wrapping(kind), collision: .Replace)
  }
  Ok()
}

proc read_archive(target: Str) [fs, io, error, process, env] -> Result[Bytes] {
  let source = fp"{target}"
  let raw = source.read_bytes()?
  let format = detected_format(raw)
  return Ok(raw) when format == ""
  Ok(archive.decompress_bytes(source, wrapping(format))?)
}

for name in ["gz", "bz2", "xz"] {
  write_archive(f"out.{name}", bytes.from_text(f"payload {name}\n"), name)
  print read_archive(f"out.{name}")?.utf8()?
  write_archive(f"out.{name}", bytes.from_text(f"again {name}\n"), name)
  print read_archive(f"out.{name}")?.utf8()?
  fp"out.{name}".remove()
}
print read_archive("missing.gz")?.len()
