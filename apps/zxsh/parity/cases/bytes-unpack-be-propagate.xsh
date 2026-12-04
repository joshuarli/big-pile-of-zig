proc exact_error_site() [error] -> Result[Int] {
  return bytes.unpack_be(b"", 1, 0)?
}
proc main() [error] { let value = exact_error_site()?; print $value }
