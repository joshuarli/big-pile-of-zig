let pattern = rx"([a-z]+):([0-9]+)"
for i in range(8) {
  let input = f"aa:{i} bb:2"
  print pattern.replace(input, with: "$2-$1")
  print pattern.replace("none", with: "!")
  print pattern.captures(input)[2]
  print pattern.matches(input)
  for letter in ["a", "b", "c", "d", "e"] {
    let other = regex.compile(letter)?
    print other.replace(input, with: "_")
  }
  print pattern.replace(input, with: "$1")
}
