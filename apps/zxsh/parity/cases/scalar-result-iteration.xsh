assert [character for character in Ok("ab")] == ["a", "b"]
assert [octet for octet in Ok(b"\xff")] == [255]
proc source() [error] -> Result[Str] { print "source"; Ok("éx") }
for character in source() { print $character }
