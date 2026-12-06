# Origin: BPOZ-247, XSH 2c92eebef src/runtime/eval/modules.rs intercept_test_host_call.
let ctx = {name: "case", file: p"case.xsh", temp_root: p".", core_dir: p".", xsh_bin: p"."}

test.error_kind(dns.lookup("", "A"), "dns-name")?
assert test.calls(ctx).is_empty(), "a call without a mock was recorded"

test.mock(ctx, "dns.reverse", {addr: "10.0.0.1"}, Ok(["one"]), times: 2)
assert dns.reverse("10.0.0.1")? == ["one"]
assert dns.reverse("10.0.0.1")? == ["one"]
test.error_kind(dns.reverse("10.0.0.1"), "test-unmatched-mock")?
let unmatched = dns.reverse("10.0.0.2")
if let Err(e) = unmatched {
  print $e.message
} else {
  print "an unmatched mock call succeeded"
}
let calls = test.calls(ctx)
print f"calls {calls.len()}"
for call in calls {
  let addr = call.args.addr.require(Str)?
  print f"{call.op} {addr}"
}
assert test.calls(ctx, "dns.reverse").len() == 4
assert test.calls(ctx, "").len() == 4
assert test.calls(ctx, "dns.lookup").is_empty()
test.error_kind(dns.lookup("", "A"), "dns-name")?
assert test.calls(ctx, "dns.lookup").is_empty(), "an unmocked op was recorded"

test.mock(ctx, "dns.nameservers", {}, Ok(["first"]))
test.mock(ctx, "dns.nameservers", {}, Ok(["second"]))
print (dns.nameservers()?[0])
print (dns.nameservers()?[0])
test.error_kind(dns.nameservers(), "test-unmatched-mock")?
print f"total {test.calls(ctx).len()}"
