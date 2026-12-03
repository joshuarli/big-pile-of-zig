error Failure = Raised
pure message(value, unused) { value.message }
let invalid = message(Failure.Raised("nominal"), {inner: []})
