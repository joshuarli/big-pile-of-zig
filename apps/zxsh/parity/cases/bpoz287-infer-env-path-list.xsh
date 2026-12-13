proc verify_path() {
  let no_paths = []
  env ({ZXSH_CASE_PATH: no_paths}) {
    assert e"ZXSH_CASE_PATH"? == ""
  }
}
verify_path()

proc verify_later_store() {
  var paths = []
  env ({ZXSH_CASE_PATH: paths}) {
    assert e"ZXSH_CASE_PATH"? == ""
  }
  paths += [p"/alpha", p"/beta"]
  env ({ZXSH_CASE_PATH: paths}) {
    assert e"ZXSH_CASE_PATH"? == "/alpha:/beta"
  }
}
verify_later_store()
