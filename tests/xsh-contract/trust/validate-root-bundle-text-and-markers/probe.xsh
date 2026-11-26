let valid = p"inputs/root-a.pem".read_bytes()?
let titled = bytes.concat([
  b"Bundle of CA Root Certificates\n\nCOMODO ECC Certification Authority\n==================================\n",
  valid,
  b"\nAutoridad de Certificaci\xc3\xb3n ra\xc3\xadz\n==============================\n",
  valid,
  b"\nFin del cat\xc3\xa1logo de certificados\n",
])
let nested = bytes.concat([b"-----BEGIN CERTIFICATE-----\n", valid])
let unknown = b"-----BEGIN UNKNOWN-----\nAAAA\n-----END UNKNOWN-----\n"
let malformed = b"----BEGIN CERTIFICATE----\n"
let end_only = b"-----END CERTIFICATE-----\n"
for item in [titled, nested, unknown, malformed, end_only] {
  let state = match net.validate_root_bundle(item) {
    Ok(_) => "accept"
    Err(_) => "refuse"
  }
  print f"bundle {state}"
}
