pure lookup(environment, key) -> Bytes {
  let value = environment.get(key) ?? b""
  bytes.concat([bytes.from_text(key), b"=", value])
}
let environment: Map[Str, Int] = {}
let found = lookup(environment, "HOME")
