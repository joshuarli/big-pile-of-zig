for ext in ["gz", ".gz", "GZ", "..GZ", "tar.gz", "TGZ", "jpeg", "txt", "log", "", ".", "nope", "md"] {
  if let info = mime.lookup_ext(ext) {
    print f"{ext}: {info.mime} [{info.exts.join(",")}]"
  } else {
    print f"{ext}: none"
  }
}
for file in [p"a/b.tar.gz", p"x.TXT", p"noext", p".bashrc", p"dir.d/file", p"a.b.c.json", p"archive.tgz", p"weird.tar.GZ"] {
  print f"{file}: {mime.lookup_path(file)?.mime ?? "none"}"
}
for value in ["Text/Plain; Charset=UTF-8", "text/plain; name=\"a b\"; a=1; A=2", "text", "text/", "text/plain; bad", "text/plain; name=\"open", "a/b;;  ; c=d ", "a/b; q=\"x\\\"y\"", "a/b; q=\"\"", "a b/c", "x/y; n=\"a\"b\""] {
  match mime.parse(value) {
    Ok(parsed) => print f"{value} -> {parsed.type} {json.encode(parsed.params)?}"
    Err(e) => print f"{value} -> err {e.message}"
  }
}
test.error_kind(mime.parse("nope"), "mime-parse")
let info: MimeInfo? = mime.lookup_ext("png")
let parsed: MimeParse = mime.parse("a/b")?
print f"{info?.mime ?? ""} {parsed.type}"
