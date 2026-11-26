let ctx: TestContext = {
  core_dir: p".",
  file: p"probe.xsh",
  name: "dns-contract",
  temp_root: p".",
  xsh_bin: p"xsh",
}
test.mock(
  ctx,
  "dns.lookup",
  {name: "example.test"},
  Ok([{name: "example.test", record: "A", value: "127.0.0.1", ttl: 60}]),
)
test.mock(ctx, "dns.resolve_host", {name: "localhost"}, Ok([{name: "localhost", family: "inet", addr: "127.0.0.1"}]))
test.mock(ctx, "dns.reverse", {addr: "127.0.0.1"}, Ok(["localhost"]))
test.mock(ctx, "dns.nameservers", {}, Ok(["127.0.0.53"]))
let record = dns.lookup("example.test", "AAAA", "127.0.0.1:5353", 2s)?[0]
let host = dns.resolve_host("localhost", "ipv4")?[0]
let reversed = dns.reverse("127.0.0.1")?[0]
assert record.value == "127.0.0.1"
assert host.family == "inet"
assert reversed == "localhost"
assert dns.nameservers()?[0] == "127.0.0.53"
assert test.calls(ctx, "dns.lookup")[0].args.name == "example.test"
assert test.calls(ctx, "dns.lookup")[0].args.record == "AAAA"
assert test.calls(ctx, "dns.lookup")[0].args.server == "127.0.0.1:5353"
assert test.calls(ctx, "dns.lookup")[0].args.timeout_ms == 2000
assert test.calls(ctx, "dns.resolve_host")[0].args.family == "ipv4"
assert test.calls(ctx, "dns.reverse")[0].args.addr == "127.0.0.1"
print f"value={record.value}"
print f"ttl={record.ttl}"
print f"name={record.name}"
print f"record={record.record}"
print f"family={host.family}"
print f"reverse={reversed}"
let call_args = test.calls(ctx, "dns.lookup")[0].args
print f"server={call_args.server.require(Str)?}"
print f"timeout_ms={call_args.timeout_ms.require(Int)?}"
