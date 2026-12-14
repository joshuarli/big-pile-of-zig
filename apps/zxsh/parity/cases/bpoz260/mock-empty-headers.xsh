test sample { |ctx|
  let response = {
    status: 200,
    reason: "OK",
    bytes: 0,
    headers: [],
    url: "https://example.test/",
    effective_url: "https://example.test/",
    redirect_count: 0,
    body: b"",
    truncated: false,
  }
  test.mock(ctx, "net.start", {url: "https://example.test/"}, Ok(response))
}
