let empty: Map[Str, Any] = {}
let document = codec.decode("json", b"{}".utf8() ?? "") ?? empty
assert document.require(Map[Str, Any])? == empty
