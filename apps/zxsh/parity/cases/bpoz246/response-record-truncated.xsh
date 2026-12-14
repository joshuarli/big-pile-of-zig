# Origin: XSH 065c8f988 crates/xsh-registry/src/records.rs net_response_type: a NetResponse with a body also carries `truncated: Bool`, so a written NetResponse record names it.
const canned: NetResponse = {
  status: 200,
  reason: "OK",
  bytes: 2,
  headers: [],
  url: "https://example.test/",
  effective_url: "https://example.test/",
  redirect_count: 0,
  body: b"ok",
  truncated: false,
}
print f"{canned.status} {canned.truncated} {canned.headers.len()}"
