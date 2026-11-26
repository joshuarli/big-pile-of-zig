##! Ported from tests/xsh/ssh-connect.xsh::test_ssh_connect_requires_exactly_one_trust_and_identity.
##! No server is contacted: option admission rejects these before any connect.

let base = {host: "127.0.0.1", port: 22, user: "deploy"}
match ssh.connect({...base, key: fp"inputs/id_ed25519", agent: fp"inputs/id_ed25519", host_key: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}) {
  Err(.Options {..}) => print "both-identities"
  else => print "unexpected-both-identities"
}
match ssh.connect({...base, agent: fp"inputs/id_ed25519", host_key: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}) {
  Err(.Options {..}) => print "agent-without-identity"
  else => print "unexpected-agent-without-identity"
}
match ssh.connect({...base, host_key: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}) {
  Err(.Options {..}) => print "no-identity"
  else => print "unexpected-no-identity"
}
match ssh.connect({...base, key: fp"inputs/id_ed25519", agent: fp"inputs/id_ed25519", agent_identity: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", host_key: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}) {
  Err(.Options {..}) => print "key-and-agent"
  else => print "unexpected-key-and-agent"
}
