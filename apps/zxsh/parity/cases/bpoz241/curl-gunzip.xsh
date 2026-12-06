# Origin: the gunzip proc of core/curl.xsh at the target, which strips a
# gzip content coding through a scratch directory with the positional call.
proc gunzip(data: Bytes) [fs, error] -> Result[Bytes] {
  let scratch = fs.tempdir()?
  let dir = scratch.host_path()?
  fp"{dir}/in.gz".write(data)
  compression.transform(fp"{dir}/in.gz", fp"{dir}/out", "gzip", true)
  Ok(fp"{dir}/out".read_bytes()?)
}

let body = b"\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\x03\xcbH\xcd\xc9\xc9\x07\x00\x86\xa6\x106\x05\x00\x00\x00"
print "decoded: ${gunzip(body)? == b"hello"}"
match gunzip(b"plain body") {
  Ok(_) => print "plain: ok"
  Err(e) => print "plain: failed"
}
