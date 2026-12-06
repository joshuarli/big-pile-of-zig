proc show(o: Record) [net] {
  match ssh.connect(o) {
    Ok(_) => print "ok"
    Err(e) => print f"{e.message} | {ssh.certainty(e)}"
  }
}
show({})
show({host: "example.invalid"})
show({host: 1})
show({host: "h", port: "x"})
show({host: "h", port: 0})
show({host: "h", port: 70000})
show({host: "h", port: 22})
show({host: "h", port: 22, user: "u"})
show({host: "h", port: 22, user: "u", timeout_ms: 0})
show({host: "h", port: 22, user: "u", timeout_ms: "x"})
show({host: "h", port: 22, user: "u", key: "k"})
show({host: "h", port: 22, user: "u", key: fp"/k"})
show({host: "h", port: 22, user: "u", agent: fp"/k"})
show({host: "h", port: 22, user: "u", agent: fp"/k", agent_identity: "x"})
show({host: "h", port: 22, user: "u", agent: fp"/k", agent_identity: "SHA256:abc"})
show({host: "h", port: 22, user: "u", key: fp"/k", agent: fp"/a"})
show({host: "h", port: 22, user: "u", key: fp"/k", host_key: 1})
show({host: "h", port: 22, user: "u", key: fp"/k", host_key: "abc"})
show({host: "h", port: 22, user: "u", key: fp"/k", host_key: "SHA256:"})
show({host: "h", port: 22, user: "u", key: fp"/k", host_key: "SHA256:abc"})
show({host: "h", port: 22, user: "u", key: fp"/k", host_key: "SHA256:abc", known_hosts: fp"/x"})
show({host: "h", port: 22, user: "u", key: fp"/k", known_hosts: fp"/nonexistent/kh"})
show({host: "h", port: 22, user: "u", key: fp"/k", known_hosts: "x"})
show({host: "h", port: 22, user: "u", key: fp"/k", host_key: null, known_hosts: null})
