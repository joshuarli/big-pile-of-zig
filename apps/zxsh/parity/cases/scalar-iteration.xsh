let characters = [character for character in "Aéé🙂\0"]
assert characters == ["A", "é", "e", "́", "🙂", "\0"]
let octets = [octet for octet in b"\0\x7f\x80\xff"]
assert octets == [0, 127, 128, 255]
var text = "éab"
let retained = collect {
  for character in text {
    text = "replacement"
    yield character
  }
}
assert retained == ["é", "a", "b"]
let view = "aé🙂z".byte_slice(1, 6)
assert [character for character in view] == ["é", "🙂"]
