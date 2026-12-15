let ok = "aGVsbG8=".base64_decode()?
print (ok.utf8()?)
print ("".base64_decode()?.len())
for text in ["aGVsbG8", "aGVs bG8=", "a", "aGVsbG8=\n", "aGVsbG8-", "!!!!", "aGk=aGk=", "aGVsbG8=="] {
  match text.base64_decode() { Ok(b) => print "ok ${b.len()}"; Err(e) => print "err ${e.message}" }
}
let bad = "@@".base64_decode()?
