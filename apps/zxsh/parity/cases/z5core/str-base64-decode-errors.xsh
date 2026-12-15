for text in ["a===", "aG==", "aGVsbG8=aGk", "aGV=", "aGVsbA==byB3b3JsZA==", "====", "aGVs\r\nbG8=", "aGk==aGk", "QQ", "QR", "QR==", "QUI", "QUJ="] {
  match text.base64_decode() { Ok(b) => print "ok ${b.len()} ${b.base64()}"; Err(e) => print "err ${e.message}" }
}
