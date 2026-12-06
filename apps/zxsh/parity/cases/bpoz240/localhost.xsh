match dns.resolve_host("localhost") {
  Ok(items) => { for item in items { print f"any: {item.name} {item.family} {item.addr}" } }
  Err(failure) => print f"any: {failure.message}"
}
match dns.resolve_host("localhost", "ipv4") {
  Ok(items) => { for item in items { print f"v4: {item.name} {item.family} {item.addr}" } }
  Err(failure) => print f"v4: {failure.message}"
}
match dns.resolve_host("localhost", "6") {
  Ok(items) => { for item in items { print f"v6: {item.name} {item.family} {item.addr}" } }
  Err(failure) => print f"v6: {failure.message}"
}
match dns.resolve_host("LOCALHOST", "V6") {
  Ok(items) => { for item in items { print f"upper: {item.name} {item.family} {item.addr}" } }
  Err(failure) => print f"upper: {failure.message}"
}
match dns.resolve_host(name: "localhost", family: "IPv4") {
  Ok(items) => { for item in items { print f"named: {item.name} {item.family} {item.addr}" } }
  Err(failure) => print f"named: {failure.message}"
}
match dns.resolve_host("127.0.0.1") {
  Ok(items) => { for item in items { print f"literal: {item.name} {item.family} {item.addr}" } }
  Err(failure) => print f"literal: {failure.message}"
}
match dns.resolve_host("::ffff:192.0.2.1") {
  Ok(items) => { for item in items { print f"literal6: {item.name} {item.family} {item.addr}" } }
  Err(failure) => print f"literal6: {failure.message}"
}
match dns.resolve_host("2001:0db8:0000:0000:0001:0000:0000:0001") {
  Ok(items) => { for item in items { print f"literal-long: {item.name} {item.family} {item.addr}" } }
  Err(failure) => print f"literal-long: {failure.message}"
}
match dns.resolve_host("::1", "ipv4") {
  Ok(items) => { for item in items { print f"filtered: {item.name} {item.family} {item.addr}" } }
  Err(failure) => print f"filtered: {failure.message}"
}
match dns.lookup("localhost") {
  Ok(items) => { for item in items { print f"a: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"a: {failure.message}"
}
match dns.lookup("localhost", "aaaa") {
  Ok(items) => { for item in items { print f"aaaa: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"aaaa: {failure.message}"
}
match dns.lookup("192.0.2.7", "A") {
  Ok(items) => { for item in items { print f"literal-a: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"literal-a: {failure.message}"
}
match dns.lookup("127.0.0.1", "AAAA") {
  Ok(items) => { for item in items { print f"literal-filtered: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"literal-filtered: {failure.message}"
}
match dns.lookup("localhost.", "A", "", 2s) {
  Ok(items) => { for item in items { print f"dotted: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"dotted: {failure.message}"
}
match dns.reverse("127.0.0.1") {
  Ok(items) => { for item in items { print f"reverse4: {item}" } }
  Err(failure) => print f"reverse4: {failure.message}"
}
match dns.reverse("::1") {
  Ok(items) => { for item in items { print f"reverse6: {item}" } }
  Err(failure) => print f"reverse6: {failure.message}"
}
match dns.nameservers() {
  Ok(items) => { for item in items { print f"nameservers: {item}" } }
  Err(failure) => print f"nameservers: {failure.message}"
}
