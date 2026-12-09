# Under test.linux_fake the kernel, module, clock and power calls answer
# XSH's fixed values and log each call.
test t1_values_and_log { |ctx|
  let root = test.temp_dir(ctx, name: "fake")?
  let log = fp"{root}/linux.jsonl"
  test.linux_fake(ctx, {log: log, root_device: "/dev/vda1", sysctl_value: "65535", hwclock_epoch_ms: 1234})?
  print (linux.root_device()?)
  print (json.encode(linux.meminfo()?)?)
  print (json.encode(linux.modules()?.collect())?)
  print (json.encode(linux.dmesg()?.collect())?)
  print (linux.is_mountpoint(p"/")?)
  print (linux.is_mountpoint(p"/proc")?)
  print (linux.is_mountpoint(p"/tmp")?)
  print (json.encode(linux.disk_usage()?.collect())?)
  print (json.encode(linux.disk_usage(p"/tmp")?.collect())?)
  print (linux.sysctl_get("kernel.pid_max")?)
  linux.sysctl_set("kernel.pid_max", "99")?
  linux.kill_all()?
  linux.kill_all(signal: "kill", except_pid1: true)?
  linux.mknod(p"dev/null", "char", 1, 3)?
  linux.insmod(p"/m.ko")?
  linux.insmod(p"/m.ko", params: "a=1 b")?
  linux.rmmod("m")?
  linux.rmmod("m", force: true)?
  linux.pivot_root(p"/new", p"/new/old")?
  linux.switch_root(p"/new", p"/sbin/init")?
  print (linux.hwclock()?)
  linux.set_hwclock(-5)?
  linux.set_system_clock(77)?
  for info in [linux.modinfo("demo_mod")?, linux.modinfo(p"/lib/x.ko")?] {
    print (f"{info.name} {info.filename} {info.description} {info.license} {info.version}")
    print (json.encode(info.params)?)
    print (json.encode(info.fields)?)
  }
  for plan in linux.module_plan("m", params: "p=1", remove: true)? {
    print (f"{plan.name} {plan.filename} {plan.params} {plan.loaded}")
  }
  let _ = linux.module_plan("m")?
  linux.modprobe("m")?
  linux.modprobe("m", params: "x", remove: true)?
  linux.depmod()?
  linux.depmod(version: "6.1")?
  linux.halt()?
  linux.poweroff()?
  linux.reboot()?
  print (log.read_text()?)
  assert false, "show the output"
}

test t2_validation { |ctx|
  let root = test.temp_dir(ctx, name: "fake")?
  let log = fp"{root}/linux.jsonl"
  test.linux_fake(ctx, {log: log})?
  for key in ["", "a..b", ".a", "a.", "a/b.c", "a\0b"] {
    match linux.sysctl_get(key) {
      Ok(_) => print ("accepted")
      Err(failure) => {
        test.error_kind(failure, "linux-sysctl")
        print (failure.message)
      }
    }
  }
  match linux.sysctl_set("a..b", "1") {
    Ok(_) => print ("accepted")
    Err(failure) => {
      test.error_kind(failure, "linux-sysctl")
      print (failure.message)
    }
  }
  for signal in ["BOGUS", "", "999"] {
    match linux.kill_all(signal: signal) {
      Ok(_) => print ("accepted")
      Err(failure) => {
        test.error_kind(failure, "invalid-signal")
        print (failure.message)
      }
    }
  }
  for args in [{kind: "socket", major: 0, minor: 0}, {kind: "block", major: -1, minor: 0}, {kind: "fifo", major: 0, minor: 4294967296}] {
    match linux.mknod(p"n", args.kind, args.major, args.minor) {
      Ok(_) => print ("accepted")
      Err(failure) => {
        test.error_kind(failure, "linux-mknod")
        print (failure.message)
      }
    }
  }
  print (log.exists()?)
  assert false, "show the output"
}

test t3_default_values { |ctx|
  test.linux_fake(ctx, {hwclock_epoch_ms: "not a number"})?
  print (linux.root_device()?)
  print (linux.sysctl_get("a.b")?)
  print (linux.hwclock()?)
  assert false, "show the output"
}
