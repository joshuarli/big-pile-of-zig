proc show(name: Str, text: Str, width: Int) {
  let lines = text.wrap(width)
  let joined = lines.join(separator: "|")
  print f"{name}={joined}"
}

show("ascii", "one two three four", 7)
show("overlong", "abcdefghij", 3)
show("spaces", "  a   b  ", 5)
show("unicode", "héllo wörld", 4)
show("cjk", "日本語 test", 2)
show("emoji", "😀😀😀", 2)
show("blank", """a

b""", 5)
show("trailing", """a
""", 5)
show("newline", "\n", 5)
show("empty", "", 5)
show("normalized", "  café  日本 😀  ", 72)
