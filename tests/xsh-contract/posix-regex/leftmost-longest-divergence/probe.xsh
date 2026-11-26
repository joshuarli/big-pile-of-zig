let posix = regex.captures_bytes("(a|ab)", b"ab", extended: true)?
let p0 = posix[0] ?? {start: -1, end: -1}
let p1 = posix[1] ?? {start: -1, end: -1}
print f"posix0={p0.start}-{p0.end} posix1={p1.start}-{p1.end}"
let lite_caps = rx"(a|ab)".captures("ab")
print f"lite0={lite_caps[0]} lite1={lite_caps[1]}"
let posix_find = regex.find_bytes("(a|ab)", b"ab", extended: true)?
print f"find0={posix_find[0].start}-{posix_find[0].end}"
