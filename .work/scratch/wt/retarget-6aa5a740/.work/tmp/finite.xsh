let quoted = rx"""^[ \t]*(['"]?)(3\.[0-9]+(?:\.[0-9]+)?)(\1)[ \t]*\z"""
assert quoted.captures(" '3.15' ") == [" '3.15' ", "'", "3.15", "'"]
assert quoted.captures("3.14.2") == ["3.14.2", "", "3.14.2", ""]
assert ! quoted.matches("'3.15\"")
assert ! quoted.matches("\"3.15")
let repeated = regex.compile(r"([éx])\1")?
assert repeated.replace("ééxxéx", with: "$1") == "éxéx"
assert rx"(a)\1".matches("aa")
