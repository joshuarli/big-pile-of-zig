proc pad(count: Int) [error] -> Result[List[Bytes]] {
  var out: List[Bytes] = []
  for _ in range(count) {
    out += [b""]
  }
  out
}

match try { pad(9223372036854775807) } {
  Ok(_) => print "ok"
  Err(failure) => print f"caught {failure.errno ?? 0} {failure.message}"
}
