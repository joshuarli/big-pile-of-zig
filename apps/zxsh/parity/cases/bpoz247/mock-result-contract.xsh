# Origin: BPOZ-247, XSH 2c92eebef module_test.rs eval_lowered_test_mock_values.
let ctx = {name: "case", file: p"case.xsh", temp_root: p".", core_dir: p".", xsh_bin: p"."}

proc mock_error(r: Result[Unit]) -> Str {
  if let Err(e) = r {
    return e.message
  }
  return "ok"
}

print (mock_error(test.mock(ctx, "dns.reverse", {}, Ok([1]))))
print (mock_error(test.mock(ctx, "dns.nameservers", {}, 5)))
print (mock_error(test.mock(ctx, "dns.lookup", {}, Ok(["x"]))))
print (mock_error(test.mock(ctx, "dns.lookup", {}, Ok([{name: "a", record: "A", value: "v"}]))))
print (mock_error(test.mock(ctx, "dns.lookup", {}, Ok([{name: "a", record: "A", value: "v", ttl: "1"}]))))
print (mock_error(test.mock(ctx, "dns.resolve_host", {}, Ok(1))))
print (mock_error(test.mock(ctx, "net.validate_root_bundle", {}, Ok(1))))
print (mock_error(test.mock(ctx, "net.request", {}, 5)))
print (mock_error(test.mock(ctx, "net.start", {}, 5)))
print (mock_error(test.mock(ctx, "net.request_many", {}, 5)))
print (mock_error(test.mock(ctx, "net.download", {}, 5)))
print (mock_error(test.mock(ctx, "net.download_many", {}, 5)))
print (mock_error(test.mock(ctx, "net.upload", {}, 5)))
print (mock_error(test.mock(ctx, "net.pool", {}, 5)))
print (mock_error(test.mock(ctx, "net.close_pool", {}, 5)))
print (mock_error(test.mock(ctx, "net.close_all_pools", {}, 5)))
print (mock_error(test.mock(ctx, "dns.reverse", {}, Ok(["x"]), times: 0)))
test.error_kind(test.mock(ctx, "dns.reverse", {}, Ok(["x"]), times: -1), "test-mock")?
print (mock_error(test.mock(ctx, "fs.unmocked", {}, 5)))
print (mock_error(test.mock(ctx, "dns.unknown", {}, 5)))
assert test.calls(ctx).is_empty()

test.mock(ctx, "dns.lookup", {}, Ok([{name: "a", record: "A", value: "v", ttl: 1, more: true}]))
let rows = dns.lookup("q")?
print f"{rows[0].name} {rows[0].value} {rows[0].ttl}"
let failure = error.fail("boom")
test.mock(ctx, "dns.reverse", {}, failure)
let answer = dns.reverse("q")
if let Err(e) = answer {
  print f"mocked failure {e.message}"
} else {
  print "the mocked failure was not returned"
}
