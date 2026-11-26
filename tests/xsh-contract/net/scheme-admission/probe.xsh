test.error_kind(net.request({method: "GET", url: "ftp://example.test/", dns_timeout: 1ms}), "net-scheme")
print "scheme refused before dns"
test.error_kind(net.pool("invalid", -1), "net-pool")
print "negative idle capacity refused"
test.error_kind(net.pool("invalid-zero", 1, 0ms), "net-pool")
print "zero idle timeout refused"
