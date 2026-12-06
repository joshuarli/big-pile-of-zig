let a = "a b".words(" ")
let b = "a b".words(sep: " ")
pure count(text: Str) -> Int { text.words().len() }
print ${count("x y")}
