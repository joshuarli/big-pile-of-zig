# Origin: BPOZ-247, XSH 2c92eebef: a rejected mock written as a statement fails the script.
let ctx = {name: "case", file: p"case.xsh", temp_root: p".", core_dir: p".", xsh_bin: p"."}
test.mock(ctx, "dns.reverse", {}, Ok([1]))
print "a rejected mock did not stop the script"
