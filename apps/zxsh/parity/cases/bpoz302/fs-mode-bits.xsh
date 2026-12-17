proc main() {
  for mode in [0o755, 0o4755, 0o2755, 0o1777, 0o002, 0o111, 0o000] {
    print f"{fs.executable(mode)} {fs.owner_executable(mode)} {fs.group_executable(mode)} {fs.other_executable(mode)} {fs.setuid(mode)} {fs.setgid(mode)} {fs.sticky(mode)} {fs.world_writable(mode)}"
  }
}
