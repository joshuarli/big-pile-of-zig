let hosts = dns.resolve_host("localhost")?
print f"nonempty={hosts.is_empty() == false}"
