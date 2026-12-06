# Origin: BPOZ-247, XSH 2c92eebef module_dns.rs: the argument records of mocked DNS calls.
let ctx = {name: "case", file: p"case.xsh", temp_root: p".", core_dir: p".", xsh_bin: p"."}

test.mock(ctx, "dns.lookup", {name: "x.test", record: "A", server: "", timeout_ms: 5000}, Ok([]))
assert dns.lookup("x.test")?.is_empty()
let call = test.calls(ctx)[0]
assert call.op == "dns.lookup"
assert call.args.name == "x.test"
assert call.args.record == "A"
assert call.args.server == ""
assert call.args.timeout_ms == 5000
test.mock(ctx, "dns.resolve_host", {name: "h", family: "any"}, Ok([]))
assert dns.resolve_host("h")?.is_empty()
assert test.calls(ctx, "dns.resolve_host")[0].args.family == "any"
test.mock(ctx, "dns.nameservers", {}, Ok([]))
assert dns.nameservers()?.is_empty()
assert test.calls(ctx, "dns.nameservers").len() == 1

test.mock(ctx, "dns.lookup", {timeout_ms: "2000"}, Ok([]))
test.mock(ctx, "dns.lookup", {nope: 1}, Ok([]))
test.mock(ctx, "dns.lookup", {timeout_ms: 2000, record: "MX"}, Ok([{name: "hit", record: "MX", value: "v", ttl: 1}]))
print (dns.lookup("q", "MX", "", 2s)?[0].name)
test.error_kind(dns.lookup("q", "MX", "", 3s), "test-unmatched-mock")?
let lookups = test.calls(ctx, "dns.lookup")
print f"lookups {lookups.len()}"
assert lookups[2].args.timeout_ms == 3000

test.mock(ctx, "dns.lookup", {record: "TXT"}, Ok([]))
assert dns.lookup("", "TXT")?.is_empty()
test.mock(ctx, "dns.resolve_host", {family: "bogus"}, Ok([{name: "n", family: "bogus", addr: "a"}]))
print (dns.resolve_host("n", "bogus")?[0].family)
test.mock(ctx, "dns.reverse", {addr: "not-an-ip-address"}, Ok(["mocked"]))
print (dns.reverse("not-an-ip-address")?[0])
