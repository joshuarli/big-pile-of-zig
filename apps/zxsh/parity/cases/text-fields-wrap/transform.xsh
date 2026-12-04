assert "hé😀".reverse() == "😀éh"
assert " one\t二  three ".count_words() == 3
assert "alpha beta_gamma".translate(" _", "--") == "alpha-beta-gamma"
assert "éaé😀".translate("é😀", "x") == "xax"
assert "a-b_c".delete(chars: "-_") == "abc"
assert "nooo   way".squeeze(chars: " o") == "no way"
assert "üüaabb".squeeze() == "üab"
assert "😀😀éé".squeeze("😀") == "😀éé"
print "ok"
