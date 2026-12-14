match archive.decompress_bytes(fp"missing.gz", max_bytes: -1) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
print "unreached"
