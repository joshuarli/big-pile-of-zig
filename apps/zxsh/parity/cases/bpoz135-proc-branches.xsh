proc choose(value, flag: Bool) { if flag { value } else { value } }
proc stop(value, flag: Bool) { if flag { return value }; value }
print ${choose(3, true)?} ${stop("a", false)?} ${stop("b", true)?}
