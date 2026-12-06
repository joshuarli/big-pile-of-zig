let captures = regex.captures_bytes("(a)?(b)", b"x\xffb", offset: 1, extended: true)?
print ${json.encode(captures)?}
print ${json.encode(regex.captures_bytes("z", b"abc")?)?}
print ${json.encode(regex.captures_bytes("^b", b"ab", offset: 1)?)?}
print ${json.encode(regex.captures_bytes("$", b"ab", offset: 2)?)?}
print ${json.encode(regex.captures_bytes("A\\(B\\)", b"xab", ignore_case: true)?)?}
print ${json.encode(regex.captures_host_bytes("a+", b"baa")?)?}
for result in [regex.captures_bytes("[", b""), regex.captures_bytes("a", b"ab", offset: -1), regex.captures_bytes("a", b"ab", offset: 3), regex.captures_bytes("\\bdev0", b"dev0", extended: true), regex.captures_bytes("a", b"a\x00"), regex.captures_host_bytes("a\\{", b"a")] {
  match result { Ok(v) => print ${json.encode(v)?}; Err(e) => print "$e.message" }
}
