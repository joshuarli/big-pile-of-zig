# The fixture is a GNU-cpio-shaped newc archive with a directory, a binary
# payload, a symlink, an empty file and a name with a space.
for entry in archive.list(p"inputs/gnu-newc.cpio", .Cpio)? {
  let kind = if entry.kind == .File { "file" } else if entry.kind == .Directory { "dir" } else if entry.kind == .Symlink { "symlink" } else { "other" }
  let link = entry.link_name ?? p""
  print f"{entry.path.display()}|{kind}|{entry.size ?? -1}|{entry.mode ?? -1}|{link.display()}|{entry.uid ?? -1}|{entry.gid ?? -1}"
}
