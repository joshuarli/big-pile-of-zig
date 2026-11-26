let digit = rx"\d+"
let d = digit.find("١٢3")
print f"digit={d.len()}:{d[0].start}:{d[0].end}"

let word = rx"\w+"
let w = word.find("éa_")
print f"word={w.len()}:{w[0].start}:{w[0].end}"

let space = rx"\s+"
let s = space.find("a b")
let nbsp = space.find("a b")
print f"space={s.len()}:{s[0].start}:{s[0].end} nbsp={nbsp.len()}"

let ci = rx"(?i)ABC"
let ci_eacute = rx"(?i)é"
let ci_kelvin = rx"(?i)k"
print f"ci_ascii={ci.matches("abc")} ci_eacute={ci_eacute.matches("É")} ci_kelvin={ci_kelvin.matches("K")}"
