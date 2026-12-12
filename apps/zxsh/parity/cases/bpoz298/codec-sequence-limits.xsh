var items: List[Any] = [0]
var i = 0
while i < 20 {
  i += 1
  items = items.extend(items)
}
let too_many = codec.encode_all("yaml", items)
match too_many {
  Ok(_) => print "unexpected success"
  Err(e) => print $e.message
}
test.error_kind(too_many, "CodecError.Limit")

var text = "x"
var j = 0
while j < 21 {
  j += 1
  text = text + text
}
var documents: List[Any] = [text]
var k = 0
while k < 6 {
  k += 1
  documents = documents.extend(documents)
}
let too_large = codec.encode_all_bytes("yaml", documents)
match too_large {
  Ok(_) => print "unexpected success"
  Err(e) => print $e.message
}
test.error_kind(too_large, "CodecError.Limit")
