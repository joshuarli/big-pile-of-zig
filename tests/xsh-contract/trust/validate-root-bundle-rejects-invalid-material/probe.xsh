let valid = p"inputs/root-a.pem".read_bytes()?
let invalid = [
  b"",
  b"\x30\x03\x02\x01\x00",
  b"-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n",
  b"-----BEGIN CERTIFICATE-----\ninvalid base64!\n-----END CERTIFICATE-----\n",
  b"-----BEGIN CERTIFICATE-----\nAAAA\n",
  b"-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----\n",
]
for item in invalid {
  let single = match net.validate_root_bundle(item) {
    Ok(_) => "accept"
    Err(_) => "refuse"
  }
  print f"single {single}"
  if !item.is_empty() {
    let mixed = match net.validate_root_bundle(bytes.concat([valid, item])) {
      Ok(_) => "accept"
      Err(_) => "refuse"
    }
    print f"mixed {mixed}"
  }
}
