test test_mock_keeps_process_error { |ctx|
  let failure = try run.text false
  test.mock(ctx, "dns.resolve_host", {name: "borrowed.test"}, failure)
  let response = dns.resolve_host("borrowed.test")
  assert response is Err(_ is ProcessError)
  assert ! (response is Ok(_))
}
