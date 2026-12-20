let overlay = {ZXSH_TEST: "value"}
assert (env (overlay) { ["ok"] }?).len() == 1
