# Origin: the checker's archive.Links in Rust XSH 2c92eebef
# (crates/xsh-registry/src/enums.rs): an unknown policy variant is refused
# with the enum's variants.
archive.extract(p"a.tar", p"o", .Tar, links: .Bogus)?
