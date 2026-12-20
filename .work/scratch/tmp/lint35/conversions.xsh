proc show(spec: Str, raw: Bytes, shift: Int) -> Result[Unit] {
  let fields = spec.split(":")
  let port = fields[1].parse_uint()?
  let scale = fields[2].trim().parse_float()? * 2.0
  let offset = -fields[3].parse_int()? + shift.require(UInt)?
  let name = raw.utf8()?
  let place = Path.parse_bytes(raw)?
  let fallback = fields[0].parse_int() ?? 7
  let captured = try { spec.parse_int()? }
  print $port $scale $offset $name $place $fallback ${captured is Err(_)} (fields[3].parse_int()?)
}

show("x:8080: 1.5 :4", b"etc", 2)?
