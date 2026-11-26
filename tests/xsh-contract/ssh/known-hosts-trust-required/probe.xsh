##! Ported from tests/xsh/ssh-connect.xsh::test_ssh_connect_requires_exactly_one_trust_and_identity at XSH 88c37ad.
##! No trust option is an option error: there is no trust on first use and no
##! default file. Two trust options are also an error. A known_hosts file with
##! no usable entry is admitted but never trusts a host.

let base = {host: "127.0.0.1", port: 1, user: "deploy", key: fp"inputs/id_ed25519"}
for name in ["negation-only", "empty-pattern", "unknown-marker", "type-mismatch", "revoked-list"] {
  match ssh.connect({...base, known_hosts: fp"inputs/{name}"}) {
    Err(.TrustMaterial {..}) => print f"{name} trust-material"
    Err(.Transport {..}) => print f"{name} accepted"
    Err(error) => print f"{name} other: {error.message}"
    Ok(_) => print f"{name} unexpected-success"
  }
}
match ssh.connect(base) {
  Err(.Options {..}) => print "no-trust options"
  Err(error) => print f"no-trust other: {error.message}"
  Ok(_) => print "no-trust unexpected-success"
}
match ssh.connect({...base, host_key: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", known_hosts: fp"inputs/negation-only"}) {
  Err(.Options {..}) => print "both-trust options"
  Err(error) => print f"both-trust other: {error.message}"
  Ok(_) => print "both-trust unexpected-success"
}
