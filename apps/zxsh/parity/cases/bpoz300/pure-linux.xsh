pure attrs(target: Path) -> Int {
  return linux.file_version(target) ?? 0
}
print "${attrs(p"/")}"
