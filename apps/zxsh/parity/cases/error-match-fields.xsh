error Failure = Usage | Offline : Timeout | Rejected(url: Str, status: Int)
pure explain(value: Failure) -> Str {
  match value {
    Failure.Usage {message} => message,
    is Timeout => "timeout",
    Failure.Rejected {status: 503, ..} => "busy",
    Failure.Rejected {url, ..} => url,
  }
}
let usage: Failure = .Usage("bad")
let offline: Failure = .Offline()
let busy: Failure = .Rejected(url: "busy-url", status: 503)
let rejected: Failure = .Rejected(url: "target", status: 400)
assert explain(usage) == "bad"
assert explain(offline) == "timeout"
assert explain(busy) == "busy"
assert explain(rejected) == "target"
print "ok"
