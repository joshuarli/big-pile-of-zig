# Origin: BPOZ-247, XSH 2c92eebef tests/xsh/runtime-type-contracts.xsh: a mock keeps a typed process error.
let ctx = {name: "case", file: p"case.xsh", temp_root: p".", core_dir: p".", xsh_bin: p"."}

proc mock_error(r: Result[Unit]) -> Str {
  if let Err(e) = r {
    return e.message
  }
  return "ok"
}

let failure = try run.text false
test.mock(ctx, "dns.resolve_host", {name: "borrowed.test"}, failure)
let response = dns.resolve_host("borrowed.test")
assert response is Err(_ is ProcessError)
if let Err(e) = response {
  print $e.message
}
let succeeded = try run.text true
print (mock_error(test.mock(ctx, "dns.resolve_host", {}, succeeded)))
print (mock_error(test.mock(ctx, "dns.reverse", {}, failure)))
assert dns.reverse("x") is Err(_ is ProcessError)
