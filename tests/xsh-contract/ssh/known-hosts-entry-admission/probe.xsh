##! Ported from docs/ssh.md::Trust at XSH 88c37ad.
##! Wildcard, negation, nondefault port and @revoked lines are admitted;
##! hashed names, @cert-authority and malformed lines are TrustMaterial.
##! Port 1 is closed, so an admitted file ends in a transport refusal.

let base = {host: "127.0.0.1", port: 1, user: "deploy", key: fp"inputs/id_ed25519"}
for name in ["wildcard", "negation", "port", "revoked", "hashed", "authority", "malformed", "empty"] {
  match ssh.connect({...base, known_hosts: fp"inputs/{name}"}) {
    Err(.TrustMaterial {..}) => print f"{name} trust-material"
    Err(.Transport {..}) => print f"{name} accepted"
    Err(error) => print f"{name} other: {error.message}"
    Ok(_) => print f"{name} unexpected-success"
  }
}
