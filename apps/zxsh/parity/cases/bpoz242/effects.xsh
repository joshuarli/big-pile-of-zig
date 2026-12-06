# Origin: archive.compress's signature in Rust XSH 2c92eebef
# (crates/xsh-registry/src/signature/modules.rs): it needs the fs effect and is
# refused in a pure function.
pure packed() -> Result[Unit] {
  archive.compress(fp"a", fp"b.gz")
}
proc unpacked() [] -> Result[Bytes] {
  archive.decompress_bytes(fp"b.gz")
}
print "unreached"
