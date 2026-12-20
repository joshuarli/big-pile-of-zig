assert [found.text for found in rx"(?u)\w+".find("Ünï_c0de ½ ४२ 文字 é")] == ["Ünï_c0de", "½", "४२", "文字", "é"]
assert [found.text for found in rx"(?u)\d+".find("a42 ४२ ½ ²")] == ["42", "४२"]
assert [found.text for found in rx"(?u)\S+".find("a b\u{3000}c\u{1F}d\u{200B}e")] == ["a", "b", "c", "d\u{200B}e"]
assert [found.text for found in rx"(?u)\b\w+\b".find("naïve café")] == ["naïve", "café"]
assert [found.text for found in rx"(?u)[^\w\s-]".find("Héllo, wörld-1! é\u{301}")] == [",", "!", "\u{301}"]
assert [found.text for found in rx"(?u)[\W\d]+".find("ab12 cd")] == ["12 "]
assert [found.text for found in rx"(?u)[^\W\d]+".find("é1_b2")] == ["é", "_b"]
assert rx"(?u)(?<!\w)é".find("aé é")[0].start == 4
assert [found.text for found in rx"\w+".find("café")] == ["caf"]
assert ! rx"\d".matches("४")
assert ! rx"\s".matches("\u{3000}")
assert [found.text for found in rx"\b\w+\b".find("naïve")] == ["na", "ve"]
assert [found.text for found in rx"(?u)\w(?-u)\w+".find("éab écd é")] == ["éab", "écd"]
