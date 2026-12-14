test linux_device_calls_have_platform_and_fake_contracts { |ctx|
  guard system.uname()?.sysname == "Darwin" else {
    test.skip("macOS platform errors")
    return
  }
  test.error_kind(linux.umount(p"/"), "linux-unsupported")
  test.error_kind(linux.mount_all(), "linux-unsupported")
  test.error_kind(linux.set_no_new_privs(), "linux-privileges")
  let dir = test.temp_dir(ctx, name: "device")?
  let log = fp"{dir}/calls.jsonl"
  test.linux_fake(ctx, {log: log})?
  let refused = test.run_xsh(ctx, r"""linux.umount(p"/")?""")?
  assert !refused.success
  assert "this block operation has no Linux fake implementation" in refused.stderr
  assert linux.block_devices()?.collect()[1].partitions == [p"/dev/vdb1"]
  assert linux.loop_attach(p"disk.img")? == p"/dev/loop0"
  assert linux.loop_list()?.collect()[0].file == p"/tmp/disk.img"
  assert linux.rfkill_list()?.collect()[0].name == "phy0"
  test.error_kind(linux.rfkill_block(-1), "linux-rfkill")
  assert linux.blkid(p"/dev/vda")?.type == "ext4"
  assert linux.fsck(p"/dev/vda")?.errors.is_empty()
  assert linux.uevent_stream()?.collect()[0].env[3].name == "DEVPATH"
  linux.mount(b"source", p"/mnt", fstype: "tmpfs", options: ["ro", "noexec"])?
  linux.umount_all(types: ["tmpfs"])?
  linux.swapon(p"/dev/vda")?
  let calls = log.read_lines()?
  assert calls[7] == r"""{"fstype":"tmpfs","op":"mount","options":"ro,noexec","source":[115,111,117,114,99,101],"target":"/mnt"}"""
  assert calls[8] == r"""{"op":"umount_all","types":"tmpfs"}"""
  assert calls[9] == r"""{"device":"/dev/vda","op":"swapon","priority":"-1"}"""
}
