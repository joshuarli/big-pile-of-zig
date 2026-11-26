let payload = p"inputs/attributes.bin".read_bytes()?
var offset = 0
while offset + 4 <= payload.len() {
  let len = bytes.unpack_le(payload, 2, offset)?
  let kind = bytes.unpack_le(payload, 2, offset + 2)?
  var data: List[Str] = []
  for index in range(offset + 4, offset + len) { data = data + [f"{payload.byte_at(index) ?? -1}"] }
  print f"{kind}:{data.join(",")}"
  offset += (len + 3) / 4 * 4
}
