proc show(a: Bytes, b: Bytes) [io] {
  let r = a.compare(b)
  print (r.equal) (r.byte) (r.line) (r.left) (r.right)
}
show(b"abc", b"abc")
show(b"abc", b"abd")
show(b"a\nbc\nx", b"a\nbc\ny")
show(b"ab", b"abc")
show(b"abc", b"ab")
show(b"", b"")
show(b"", b"x")
show(b"\n\n", b"\n\nq")
show(b"z", b"a")
