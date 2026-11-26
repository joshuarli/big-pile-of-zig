let c = regex.captures_bytes("(a)?(b)", b"x\xffb", offset: 1, extended: true)?
let c0 = c[0] ?? {start: -1, end: -1}
let c2 = c[2] ?? {start: -1, end: -1}
print f"len={c.len()} c0={c0.start}-{c0.end} c1null={c[1] == null} c2={c2.start}-{c2.end} c9null={c[9] == null}"
print f"z={(regex.captures_bytes("z", b"abc")?).is_empty()}"
print f"anchored={(regex.captures_bytes("^b", b"ab", offset: 1)?).is_empty()}"
let icase = regex.captures_bytes("abc", b"xABCy", offset: 1, ignore_case: true)?
let i0 = icase[0] ?? {start: -1, end: -1}
print f"icase={i0.start}-{i0.end}"
