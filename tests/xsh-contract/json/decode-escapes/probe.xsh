let decoded = json.decode("{\"quote\":\"\\\"\",\"line\":\"a\\nb\",\"snow\":\"\\u2603\",\"music\":\"\\uD834\\uDD1E\"}")?
print json.get(decoded, ["quote"])?.require(Str)?
print json.get(decoded, ["line"])?.require(Str)?
print json.get(decoded, ["snow"])?.require(Str)?
print json.get(decoded, ["music"])?.require(Str)?
match json.decode("not json") {
  Err(CodecError.Syntax {..}) => print "not json Syntax"
  else => print "unexpected"
}
