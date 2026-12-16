let text = "éx"
for character in text { print $character }
let characters = [character for character in text]
let payload = b"\x00\xff"
for octet in payload {
  # preserve this body comment
  let _ = octet
}
for character in [part for part in text].join("") { let _ = character }
for character in "ab" { let _ = character }
print ${characters.len()}
