# Without a test fake, the linux kernel, module, clock and power calls fail
# on macOS with XSH's platform error.
proc show(label: Str, failure: Error) {
  print (f"{label}: {failure.message}")
}

if let Err(failure) = linux.root_device() { show("root_device", failure) }
if let Err(failure) = linux.meminfo() { show("meminfo", failure) }
if let Err(failure) = linux.modules() { show("modules", failure) }
if let Err(failure) = linux.dmesg() { show("dmesg", failure) }
if let Err(failure) = linux.is_mountpoint(p"/") { show("is_mountpoint", failure) }
if let Err(failure) = linux.disk_usage() { show("disk_usage", failure) }
if let Err(failure) = linux.disk_usage(p"/tmp") { show("disk_usage path", failure) }
if let Err(failure) = linux.sysctl_get("kernel..x") { show("sysctl_get", failure) }
if let Err(failure) = linux.sysctl_set("kernel.x", "1") { show("sysctl_set", failure) }
if let Err(failure) = linux.kill_all() { show("kill_all", failure) }
if let Err(failure) = linux.kill_all(signal: "KILL", except_pid1: true) { show("kill_all KILL", failure) }
if let Err(failure) = linux.mknod(p"/tmp/x", "socket", -1, 0) { show("mknod", failure) }
if let Err(failure) = linux.insmod(p"/x.ko") { show("insmod", failure) }
if let Err(failure) = linux.insmod(p"/x.ko", params: "a=1") { show("insmod params", failure) }
if let Err(failure) = linux.rmmod("x") { show("rmmod", failure) }
if let Err(failure) = linux.rmmod("x", force: true) { show("rmmod force", failure) }
if let Err(failure) = linux.pivot_root(p"/a", p"/a/b") { show("pivot_root", failure) }
if let Err(failure) = linux.switch_root(p"/a", p"/sbin/init") { show("switch_root", failure) }
if let Err(failure) = linux.hwclock() { show("hwclock", failure) }
if let Err(failure) = linux.set_hwclock(5) { show("set_hwclock", failure) }
if let Err(failure) = linux.set_system_clock(5) { show("set_system_clock", failure) }
if let Err(failure) = linux.modinfo("x") { show("modinfo", failure) }
if let Err(failure) = linux.modinfo(p"/x.ko") { show("modinfo path", failure) }
if let Err(failure) = linux.module_plan("x") { show("module_plan", failure) }
if let Err(failure) = linux.module_plan("x", params: "a=1", remove: true) { show("module_plan remove", failure) }
if let Err(failure) = linux.modprobe("x") { show("modprobe", failure) }
if let Err(failure) = linux.modprobe("x", params: "a", remove: true) { show("modprobe remove", failure) }
if let Err(failure) = linux.depmod() { show("depmod", failure) }
if let Err(failure) = linux.depmod(version: "6.1") { show("depmod version", failure) }
if let Err(failure) = linux.halt() { show("halt", failure) }
if let Err(failure) = linux.poweroff() { show("poweroff", failure) }
if let Err(failure) = linux.reboot() { show("reboot", failure) }
