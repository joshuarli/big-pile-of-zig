type QueuedError = {errno: Int, ttl: Int?}

pure parse(data: Bytes) -> QueuedError? {
  return null when data.len() == 0
  let errno = data.byte_at(0) ?? 0
  {errno: errno, ttl: null}
}

assert parse(b"") == null
let e = parse(b"\x03")
assert e != null and e.errno == 3 and e.ttl == null
