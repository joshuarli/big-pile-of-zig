for mode in [0o4755, 0o2710, 0o1777, 0o0644, 0o0001, -1, 0o7777] {
  print "${mode} ${fs.setuid(mode)} ${fs.setgid(mode)} ${fs.sticky(mode)} ${fs.world_writable(mode)} ${fs.owner_executable(mode)} ${fs.group_executable(mode)} ${fs.other_executable(mode)} ${fs.executable(mode)}"
}
