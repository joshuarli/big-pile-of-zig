let entries = {character: character.byte_len() for character in "aé"}
assert entries.get("a")? == 1
assert entries.get("é")? == 2
let repeated = {word: word.byte_len() for word in ["a", "bb", "a"]}
assert repeated.get("a")? == 1
assert repeated.get("bb")? == 2
let duplicate = {["same"]: number for number in [1, 2, 3]}
assert duplicate.get("same")? == 3
