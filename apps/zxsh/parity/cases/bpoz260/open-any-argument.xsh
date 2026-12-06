proc take(value: Any) -> Int { 1 }

test sample { |ctx|
  let pending = []
  let count = take(pending)
  test.mock(ctx, "dns.nameservers", {}, Ok(pending))
}
