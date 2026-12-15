pure b32(text: Str) -> Result[Bytes] { text.base32_decode() }
pure b64(text: Str) -> Result[Bytes] { text.base64_decode() }
assert b32("MY")?.utf8()? == "f"
assert b64("QQ==")?.utf8()? == "A"
assert (["NBUQ===="] |> par-map(jobs: 1) { |text| text.base32_decode()?.utf8()? }) == ["hi"]
for text in ["", "MFRGGZDF", "mfrggzdf", "mf rg\tgz\ndf", "MY======", "my======", "MY", "NBUQ====EE======", "MZX", "!!!!", "M=======", "MB"] {
  match text.base32_decode() { Ok(b) => print "ok ${b.len()} ${b.base32()}"; Err(e) => print "err ${e.message}" }
}
