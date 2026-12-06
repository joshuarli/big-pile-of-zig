# Origin: BPOZ-247, XSH 2c92eebef signature/modules.rs: test.mock and test.calls parameter types.
let ctx = {name: "case", file: p"case.xsh", temp_root: p".", core_dir: p".", xsh_bin: p"."}
# test_mock_argument_types
if true {
  test.mock(ctx, "dns.reverse", 1, Ok([]))
  test.mock(ctx, 5, {}, Ok([]))
  test.mock(ctx, "dns.reverse", {})
  test.mock(ctx, "dns.reverse", {}, Ok([]), times: "2")
  assert test.calls(ctx, 1).is_empty()
  assert test.calls("ctx").is_empty()
}
