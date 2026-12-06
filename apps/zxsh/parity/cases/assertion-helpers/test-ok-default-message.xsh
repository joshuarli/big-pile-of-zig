for outcome in [test.ok(false), test.ok(true, message: "unused"), test.ok(message: "", condition: false)] {
  match outcome {
    Err(AssertionError.Failed {message: message}) => print f"failed: [{message}]"
    Ok(_) => print "passed"
  }
}
