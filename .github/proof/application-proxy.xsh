# Local route refusal, caller env overlay, and pooled per-route selection.
let url = "https://zxsh-proxy.invalid/fixture"
let proxy_a = "http://127.0.0.1:0"
let proxy_b = "http://127.0.0.2:0"
let pool = net.pool("same-proxy-pool", 2, 5s)?
for proxy in [proxy_a, proxy_b, proxy_a] {
  let expected = proxy.replace("http://", with: "")
  env ({https_proxy: proxy, HTTPS_PROXY: proxy, no_proxy: "", NO_PROXY: ""}) {
    match net.download({url: url, dest: p"one.out", pool: "same-proxy-pool", timeout: 5s}) {
      Ok(_) => assert false, "proxy refusal unexpectedly succeeded"
      Err(problem) => assert f"proxy {expected}:" in problem.message, problem.message
    }
    let results = net.download_many({downloads: [{url: url, dest: p"two.out"}, {url: url, dest: p"three.out"}], pool: "same-proxy-pool", concurrency: 2, timeout: 5s})?
    assert results.len() == 2
    for result in results {
      match result {
        Ok(_) => assert false, "batch proxy refusal unexpectedly succeeded"
        Err(problem) => assert f"proxy {expected}:" in problem.message, problem.message
      }
    }
  }
  assert ! p"one.out".exists()? and ! p"two.out".exists()? and ! p"three.out".exists()?
  print f"overlay + pooled ordered batch at {expected}: ok"
}
let port = p"redirect.port".read_text()?.trim()
let redirect = f"http://127.0.0.1:{port}/begin"
env ({https_proxy: proxy_a, HTTPS_PROXY: proxy_a, no_proxy: "", NO_PROXY: ""}) {
  match net.download({url: redirect, dest: p"redirect.out", pool: "same-proxy-pool", redirects: 2, timeout: 5s}) {
    Ok(_) => assert false, "redirect proxy refusal unexpectedly succeeded"
    Err(problem) => assert "proxy 127.0.0.1:0:" in problem.message, problem.message
  }
}
assert ! p"redirect.out".exists()?
net.close_all_pools()?
print "HTTP loopback bypass to HTTPS proxy redirect: ok"
