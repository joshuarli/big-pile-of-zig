##! Ported from src/modules/ssh.rs::config_from_options at XSH 88c37ad.
##! An agent request without a well formed SHA256 fingerprint is an option error.

match ssh.connect({
  host: "127.0.0.1",
  port: 22,
  user: "deploy",
  agent: fp"inputs/no-agent.sock",
  agent_identity: "not-a-fingerprint",
  host_key: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
}) {
  Err(error) => print $error.message
  else => print "unexpected-fingerprint-accepted"
}
