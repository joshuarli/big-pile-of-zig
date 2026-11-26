test.error_kind(dns.lookup("", "A"), "dns-name")
print "empty-name"
test.error_kind(dns.lookup("example.test", "TXT"), "dns-record")
print "record"
test.error_kind(dns.resolve_host("127.0.0.1", "bogus"), "dns-family")
print "family"
test.error_kind(dns.reverse("not-an-ip-address"), "dns-address")
print "address"
