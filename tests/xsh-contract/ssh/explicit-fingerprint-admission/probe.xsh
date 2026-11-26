##! Ported from docs/ssh.md::Trust at XSH 88c37ad.
##! One unpadded-base64 SHA256 digest is the explicit fingerprint form.
##! A padded digest, a digest without the SHA256: prefix and other text are
##! TrustMaterial; a well formed pin with no server is a transport refusal.

let base = {host: "127.0.0.1", port: 1, user: "deploy", key: fp"inputs/id_ed25519"}
for pin in ["SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=", "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", "not-a-fingerprint"] {
  match ssh.connect({...base, host_key: pin}) {
    Err(.TrustMaterial {..}) => print "pin trust-material"
    Err(.Transport {..}) => print "pin accepted"
    Err(error) => print f"pin other: {error.message}"
    Ok(_) => print "pin unexpected-success"
  }
}
