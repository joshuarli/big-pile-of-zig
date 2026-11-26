let valid = p"inputs/root-a.pem".read_bytes()?
let titled = bytes.concat([b"COMODO ECC Certification Authority\n==================================\n", valid, b"Root bundle footer\n"])
let repeated = bytes.concat([valid, b"\n# extra root\n", valid])
for bundle in [valid, titled, repeated] {
  let state = match net.validate_root_bundle(bundle) {
    Ok(_) => "accept"
    Err(_) => "refuse"
  }
  print f"bundle {state}"
}
