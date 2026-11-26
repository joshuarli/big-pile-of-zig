let boundary = rx"\ba"
print f"ea={boundary.matches("éa")} space_a={boundary.matches(" a")}"
let tail = rx"a\b"
print f"a_e={tail.matches("aé")}"
let both = rx"\b\w+\b"
let b1 = both.find("éa")
let b2 = both.find("aé")
print f"word_ea={b1.len()}:{b1[0].start}:{b1[0].end} word_ae={b2.len()}:{b2[0].start}:{b2[0].end}"
let not_boundary = rx"\Bé"
print f"not_boundary={not_boundary.matches("aé")}"
