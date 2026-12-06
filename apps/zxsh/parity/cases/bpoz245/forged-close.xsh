proc forge() [net, error] -> Result[Unit, SshError] {
  ssh.close({token: "0123456789abcdef"})
}
