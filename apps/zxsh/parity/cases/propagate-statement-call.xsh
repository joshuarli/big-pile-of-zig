proc read() {
  let size = env.int("ZXSH_PARITY_SIZE")?
  print $size
}
read()
