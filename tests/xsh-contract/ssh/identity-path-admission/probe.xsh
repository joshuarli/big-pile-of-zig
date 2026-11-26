##! Ported from src/modules/ssh.rs::config_from_options at XSH 88c37ad.
##! Identity sources are Paths supplied by the caller, never strings or
##! environment values; option admission rejects the wrong type before a connect.

match ssh.connect({
  host: "127.0.0.1",
  port: 22,
  user: "deploy",
  key: "not-a-path",
  host_key: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
}) {
  Err(.Options {..}) => print "key-path-required"
  else => print "unexpected-key-string"
}
match ssh.connect({
  host: "127.0.0.1",
  port: 22,
  user: "deploy",
  agent: "not-a-path",
  agent_identity: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
  host_key: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
}) {
  Err(.Options {..}) => print "agent-path-required"
  else => print "unexpected-agent-string"
}
