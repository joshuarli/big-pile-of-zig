let stripped = rx"^[[:space:]]+".replace(" \t text ", with: "")
assert stripped == "text "
assert rx"[ab]".replace("abcab", with: "X") == "XXcXX"
