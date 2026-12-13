test storage_discovery_uses_roots_under_fake { |ctx|
  let root = test.temp_dir(ctx, name: "discovery")?
  let sys = fp"{root}/sys"
  let dev = fp"{root}/dev"
  let log = fp"{root}/calls"
  fp"{sys}/block/sdaa/device".mkdir(parents: true)?
  fp"{sys}/block/sdb/queue".mkdir(parents: true)?
  fp"{sys}/block/sdb1".mkdir(parents: true)?
  fp"{sys}/block/nvme10n2/device".mkdir(parents: true)?
  fp"{sys}/class/nvme/nvme10".mkdir(parents: true)?
  fp"{sys}/block/sdb/size".write("7\n")?
  fp"{sys}/block/sdb/queue/rotational".write("1\n")?
  fp"{sys}/block/nvme10n2/device/model".write("  namespace model \n")?
  test.linux_fake(ctx, {log: log})?
  let records = linux.storage_candidates(sys_root: sys, dev_root: dev)?
  assert [item.name for item in records] == ["sdb", "sdaa", "nvme10", "nvme10n2"]
  assert records[0].size_bytes == 3584
  assert records[0].rotational == true
  assert records[2].path == fp"{dev}/nvme10"
  assert records[3].controller == records[2].path
  assert records[3].model == "namespace model"
  assert log.read_text()? == r"""{"fd":"","op":"storage_candidates"}""" + "\n"
}
