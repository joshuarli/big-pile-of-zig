proc trimmed(name: Str, text: Str) {
  let value = text.trim()
  print f"{name}=[{value}]"
}

proc selected(name: Str, text: Str, delimiter: Str) {
  let items = text.fields(delimiter: delimiter)
  let joined = items.join(separator: "|")
  print f"{name}={joined}"
}

trimmed("ascii", " \t alpha \r\n ")
trimmed("nbsp", "\u{00a0}héllo\u{2028}")
trimmed("ideographic", "\u{3000}日本\u{3000}")
trimmed("zero-width", "\u{200b}alpha\u{200b}")
selected("runs", "  alpha \t beta \n gamma ", "")
selected("literal", "a:b::c", ":")
selected("multi", " alpha::beta::gamma ", "::")
selected("none", "alpha beta", ",")
selected("whitespace-alias", "a b", "")
selected("multibyte", "aéb", "é")
