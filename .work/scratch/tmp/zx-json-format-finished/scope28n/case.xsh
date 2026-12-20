let overlay = {ZXSH_TEST: "value"}
assert (env (overlay) { ["ok"] }) is Ok(_)
