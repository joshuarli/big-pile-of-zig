proc compact() -> Bytes {
  let result = bytes.squeeze(b"aaa", 256)
  return result?
}
print ${compact().len()}
