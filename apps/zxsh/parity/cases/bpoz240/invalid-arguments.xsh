match dns.lookup("", "A") {
  Ok(items) => { for item in items { print f"empty: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"empty: {failure.message}"
}
match dns.lookup("a\0b") {
  Ok(items) => { for item in items { print f"nul: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"nul: {failure.message}"
}
match dns.lookup("example.test", "TXT") {
  Ok(items) => { for item in items { print f"txt: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"txt: {failure.message}"
}
match dns.lookup("example.test", "A", "127.0.0.1\0") {
  Ok(items) => { for item in items { print f"server-nul: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"server-nul: {failure.message}"
}
match dns.lookup("example.test", "") {
  Ok(items) => { for item in items { print f"empty-record: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"empty-record: {failure.message}"
}
match dns.resolve_host("127.0.0.1", "bogus") {
  Ok(items) => { for item in items { print f"family: {item.name} {item.family} {item.addr}" } }
  Err(failure) => print f"family: {failure.message}"
}
match dns.resolve_host("127.0.0.1", "aNy") {
  Ok(items) => { for item in items { print f"family-mixed: {item.name} {item.family} {item.addr}" } }
  Err(failure) => print f"family-mixed: {failure.message}"
}
match dns.resolve_host("", "bogus") {
  Ok(items) => { for item in items { print f"family-first: {item.name} {item.family} {item.addr}" } }
  Err(failure) => print f"family-first: {failure.message}"
}
match dns.resolve_host("") {
  Ok(items) => { for item in items { print f"host-empty: {item.name} {item.family} {item.addr}" } }
  Err(failure) => print f"host-empty: {failure.message}"
}
match dns.reverse("not-an-ip-address") {
  Ok(items) => { for item in items { print f"address: {item}" } }
  Err(failure) => print f"address: {failure.message}"
}
match dns.reverse("1.2.3") {
  Ok(items) => { for item in items { print f"short: {item}" } }
  Err(failure) => print f"short: {failure.message}"
}
match dns.reverse("01.2.3.4") {
  Ok(items) => { for item in items { print f"octal: {item}" } }
  Err(failure) => print f"octal: {failure.message}"
}
match dns.reverse("fe80::1%lo0") {
  Ok(items) => { for item in items { print f"zone: {item}" } }
  Err(failure) => print f"zone: {failure.message}"
}
match dns.reverse("") {
  Ok(items) => { for item in items { print f"empty-address: {item}" } }
  Err(failure) => print f"empty-address: {failure.message}"
}
let unchecked = dns.lookup("example.test", "MX")?
print unchecked.len()
