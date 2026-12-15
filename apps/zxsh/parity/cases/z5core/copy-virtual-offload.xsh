tempdir base {
  let copied = fs.copy_file(p"/proc/version", fp"{base}/v")?
  print (copied.bytes > 0)
  print (copied.method)
  print (if copied.offload_error == null { "none" } else { "failed" })
}
