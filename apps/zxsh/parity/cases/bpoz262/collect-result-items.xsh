# Origin: tests/xsh/collect.xsh in Rust XSH 2c92eebef. A yielded Err takes
# its success type from the Result items the block yielded before it, in a
# direct yield, a nested branch and a block value.
let results = collect {
  yield Ok("a")
  yield Err(error.failure("no"))
  if true {
    yield Err(error.failure("branch"))
  }
  yield { Err(error.failure("block")) }
  yield Ok("b")
}
print results.len()
assert results[1] is Err(_)
for item in results {
  match item {
    Ok(text) => print f"ok {text}"
    Err(failure) => print f"err {failure.message}"
  }
}
