# Origin: BPOZ-247, XSH 2c92eebef: mocks and call records belong to one test.
test test_installs_a_mock { |ctx|
  test.mock(ctx, "dns.reverse", {}, Ok(["scoped"]), times: 5)
  assert dns.reverse("not-an-ip-address")? == ["scoped"]
  assert test.calls(ctx).len() == 1
}

test test_sees_no_mock_from_another_test { |ctx|
  assert test.calls(ctx).is_empty()
  test.error_kind(dns.reverse("not-an-ip-address"), "dns-address")?
  assert test.calls(ctx).is_empty()
}
