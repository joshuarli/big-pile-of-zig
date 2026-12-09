proc f() [error] {
  p"b".write("x")
  p"b".write_atomic("x")
  let _ = p"a".read_text()?
  let _ = p"a".read_bytes()?
  let _ = p"a".read_lines()?
  let _ = p"a".exists()
  let _ = p"a".is_dir()
  p"c".mkdir()
}
