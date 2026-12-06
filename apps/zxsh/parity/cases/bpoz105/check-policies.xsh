# Origin: the archive.extract signature in Rust XSH 2c92eebef
# (crates/xsh-registry/src/signature/modules.rs): each policy enum is a
# module type an annotation can name, and strip_components takes a UInt.
proc show(label: Str, outcome: Result[Unit, ArchiveError]) [io] {
  match outcome {
    Ok(_) => print f"{label}: ok"
    Err(failure) => print f"{label}: {failure.message}"
  }
}
let mode: archive.Modes = .Exact
let owner: archive.Ownership = .Ignore
let special: archive.Special = .Refuse
let links: archive.Links = .Verbatim
let collision: archive.Collision = .Refuse
show("typed", archive.extract(p"a.tar", p"o", .Tar, modes: mode, ownership: owner, special: special, links: links, collision: collision, strip_components: 2))
