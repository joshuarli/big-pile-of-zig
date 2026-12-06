let wide = rx"[\x{1100}-\x{115f}\x{2e80}-\x{303e}\x{ac00}-\x{d7a3}\x{ff00}-\x{ff60}]"
let zero = rx"[\x{300}-\x{36f}\x{200b}-\x{200f}]"
var counts = [0, 0, 0]
for round in range(200) {
  for item in ["a", "뉐", "：", "\u{200b}", "\u{301}", "b"] {
    if wide.matches(item) { counts[0] += 1 }
    if zero.matches(item) { counts[1] += 1 }
    if rx"[a-c]".matches(item) { counts[2] += 1 }
  }
}
print f"{counts[0]} {counts[1]} {counts[2]}"
print f"{rx"ab".matches("c")} {rx"a".matches("bc")} {rx"bc".matches("abc")} {rx"^a$".matches("a")} {rx"^a$".matches("ab")}"
print f"{rx"[a-c]".matches("xxxxxxxxxb")} {rx"[a-c]".matches("xxxxxxxxxx")}"
