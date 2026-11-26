if system.uname()?.sysname == "Linux" {
  let s = linux.sample(proc_root: p"inputs")?
  print f"uptime_ms={s.uptime_ms}"
  print f"cpu={s.cpu.user},{s.cpu.nice},{s.cpu.system},{s.cpu.idle},{s.cpu.iowait},{s.cpu.irq},{s.cpu.softirq},{s.cpu.steal}"
  print f"memory={s.memory.total},{s.memory.free},{s.memory.available},{s.memory.buffers},{s.memory.cached},{s.memory.shared},{s.memory.sreclaimable},{s.memory.swap_total},{s.memory.swap_free}"
  print f"counters={s.context_switches},{s.processes_created},{s.running},{s.blocked},{s.interrupts},{s.page_in_kib},{s.page_out_kib},{s.swap_in_pages},{s.swap_out_pages}"
  for p in s.processes {
    print f"process={p.pid},{p.parent_pid},{p.command},{p.argv},{p.user_ticks},{p.system_ticks},{p.start_ticks},{p.start_time_ms},{p.pgrp},{p.session},{p.tty},{p.nice},{p.thread_count},{p.processor},{p.rss_bytes},{p.vsize_bytes}"
  }
  for d in s.disks {
    print f"disk={d.name},{d.major},{d.minor},{d.reads_completed},{d.reads_merged},{d.sectors_read},{d.read_ms},{d.writes_completed},{d.writes_merged},{d.sectors_written},{d.write_ms},{d.in_flight},{d.io_ms},{d.weighted_io_ms}"
  }
} else {
  print "not-run: Linux sampling"
}
