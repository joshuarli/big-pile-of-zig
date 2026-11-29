assert "é".byte_len() == 2
assert "".count_lines() == 0
assert "a\nb\n".count_lines() == 2
assert "é".byte_at(0) == 195
assert "é".byte_at(1) == 169
assert ("é".byte_at(-1) ?? 91) == 91
assert ("é".byte_at(2) ?? 91) == 91
assert "alphabet".starts_with("alpha")
assert !"beta".starts_with("alpha")
assert " \talpha\n".trim() == "alpha"
