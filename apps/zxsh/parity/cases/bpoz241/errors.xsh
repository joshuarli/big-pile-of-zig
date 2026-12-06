# Origin: the contract errors of compression.transform at the target
# (src/modules/compression.rs): argument rules, format lists, level ranges,
# host failures and an existing destination left untouched.
proc show(label: Str, r: Result[Unit]) [io] {
  match r { Ok(_) => print "$label: ok"; Err(e) => print "$label: $e.message" }
}
let src = fp"plain"
src.write("hello\n")
fp"empty".write("")
for format in ["gzip", "bzip2", "xz", "lzma", "zstd"] {
  show(f"{format} empty", compression.transform(fp"empty", fp"e-{format}", format, decode: true))
}
show("missing", compression.transform(fp"nope", fp"x", "gzip"))
show("gzip level", compression.transform(src, fp"x", "gzip", level: 12))
show("xz level", compression.transform(src, fp"x", "xz", level: -1))
show("zstd level decode", compression.transform(src, fp"x", "zstd", decode: true, level: 99))
show("bzip2 level", compression.transform(src, fp"x", "bzip2", level: 0))
show("same", compression.transform(src, src, "gzip"))
show("test dest", compression.transform(src, fp"y", "gzip", decode: true, test: true))
show("test encode", compression.transform(src, null, "gzip", test: true))
show("pass encode", compression.transform(src, null, "gzip", pass_through: true))
show("pass dest", compression.transform(src, fp"y", "gzip", decode: true, pass_through: true))
show("unsupported", compression.transform(src, null, "lz4"))
show("auto encode", compression.transform(src, fp"a", "auto"))
show("list encode", compression.transform(src, fp"b", "xz,lzma"))
show("auto in list", compression.transform(src, null, "xz,auto", decode: true))
show("empty in list", compression.transform(src, null, "xz,", decode: true))
show("unknown in list", compression.transform(src, null, "xz,lz4", decode: true))
show("unrecognized", compression.transform(src, null, "auto", decode: true))
fp"plain.lz".write(b"LZIP\x01\x0c\0\0\0\0\0\0\0\0\0")
show("lzip", compression.transform(fp"plain.lz", null, "auto", decode: true))
show("first", compression.transform(src, fp"p.gz", "gz"))
show("exists", compression.transform(src, fp"p.gz", "gz"))
fp"keep".write("kept\n")
show("corrupt keeps", compression.transform(src, fp"keep", "gzip", decode: true, overwrite: true))
print "keep: ${fp"keep".read_text()?.trim()}"
show("dir source", compression.transform(fp".", fp"q", "gzip"))
match compression.gzip_name(src) { Ok(_) => print "name: ok"; Err(e) => print "name: $e.message" }
match compression.gzip_name(fp"nope") { Ok(_) => print "name missing: ok"; Err(e) => print "name missing: $e.message" }
for name in ["plain", "empty", "plain.lz", "p.gz", "keep"] { fp"{name}".remove()? }
