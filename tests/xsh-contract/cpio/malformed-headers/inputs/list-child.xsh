let name = env.Path.CPIO_FIXTURE?
for entry in archive.list(fp"inputs/{name}.cpio", .Cpio)? {
  print entry.path.display()
}
