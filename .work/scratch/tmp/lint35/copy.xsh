proc show(spec: Str, raw: Bytes, shift: Int) -> Result[Unit] {
  let fields = spec.split(":")
  let port = fields[1] as UInt
  let scale = fields[2].trim() as Float * 2.0
  let offset = -(fields[3] as Int) + shift as UInt
  let name = raw as Str
  let place = raw as Path
  let fallback = fields[0].parse_int() ?? 7
  let captured = try { spec as Int }
  print $port $scale $offset $name $place $fallback ${captured is Err(_)} (fields[3] as Int)
}

show("x:8080: 1.5 :4", b"etc", 2)?
