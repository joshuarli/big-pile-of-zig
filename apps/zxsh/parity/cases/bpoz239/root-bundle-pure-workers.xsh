pure accepts(pem: Bytes) -> Bool {
  match net.validate_root_bundle(pem) {
    Ok(_) => true
    Err(_) => false
  }
}
print f"{accepts(b"")}"
let results = [b"", b"x", b"-----BEGIN CERTIFICATE-----\n"] |> par-map(jobs: 2) { |pem| accepts(pem) } |> collect()
for r in results { print f"{r}" }
