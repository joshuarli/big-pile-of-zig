let server = env.get_or("XSH_DNS_TEST_SERVER", "")?
if server == "" {
  print "skipped"
} else {
  let a = dns.lookup("fixture.test", "A", server, 1s)?
  let aaaa = dns.lookup("fixture.test", "AAAA", server, 1s)?
  assert a[0].name == "fixture.test"
  assert a[0].record == "A"
  assert a[0].value == "192.0.2.10"
  assert a[0].ttl == 60
  assert aaaa[0].name == "fixture.test"
  assert aaaa[0].record == "AAAA"
  assert aaaa[0].value == "2001:db8::42"
  assert aaaa[0].ttl == 60
  print f"a={a[0].name}|{a[0].record}|{a[0].value}|{a[0].ttl}"
  print f"aaaa={aaaa[0].name}|{aaaa[0].record}|{aaaa[0].value}|{aaaa[0].ttl}"
  let chain = dns.lookup("cname.test", "A", server, 1s)?
  print f"chain={chain[0].name}|{chain[0].value}|{chain[0].ttl}"
  test.error_kind(dns.lookup("truncated.test", "A", server, 1s), "dns-truncated")
  print "truncated"
}
