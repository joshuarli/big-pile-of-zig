for text in ["", "   ", "one", "  a  b\tc\nd  ", "x\r\ny", "a\u{3000}b\u{a0}c\u{2003}d", "tab\u{b}vt\u{c}ff\u{85}nel\u{1c}fs", "1,234 567"] {
  let words = text.words()
  print f"{words.len()} [{words.join("|")}]"
}
let words: List[Str] = "Thu, 01 Jan 1970 00:00:00 GMT".replace(",", with: "").words()
print ${words[3]}
