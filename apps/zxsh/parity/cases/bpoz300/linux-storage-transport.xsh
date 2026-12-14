test storage_fixture_replays_and_never_touches_descriptor { |ctx|
  let dir = test.temp_dir(ctx, name: "storage")?
  let fixture = fp"{dir}/storage.jsonl"
  let log = fp"{dir}/calls.jsonl"
  if system.uname()?.sysname == "Darwin" {
    test.error_kind(linux.sg_io(123, b"\x00"), "linux-unsupported")
  }
  test.linux_fake(ctx, {log: log})?
  test.error_kind(linux.sg_io(123, b"\x00"), "linux-storage-fake")
  fixture.write(r"""{"op":"sg_io","cdb":"AA==","status":2,"sense":"AQI="}
{"op":"nvme_namespace_id","nsid":23}
{"op":"nvme_admin","opcode":10,"cdw10":258,"result":37}
{"op":"sg_io","cdb":"Eg==","errno":5}
""")?
  test.linux_fake(ctx, {storage_fixture: fixture, log: log})?
  let scsi = linux.sg_io(123, b"\x00")?
  assert scsi.status == 2 and scsi.sense == b"\x01\x02" and scsi.data == b""
  assert linux.nvme_namespace_id(123)? == 23
  assert linux.nvme_get_feature(123, 2, select: 1)?.result == 37
  match linux.sg_io(123, b"\x12") {
    Ok(_) => assert false, "accepted a recorded failure"
    Err(e) => assert e.errno == 5
  }
  test.error_kind(linux.sg_io(123, b"\x03"), "linux-storage-fake")
  test.error_kind(linux.sg_io(123, b"\x2a"), "linux-sg-io")
  let lines = log.read_lines()?
  assert lines.len() == 7
  assert lines[2] == r"""{"fd":"123","op":"nvme_namespace_id"}"""
  fixture.write(r"""{"op":"nvme_namespace_id","nsid":24}""")?
  assert linux.nvme_namespace_id(123)? == 24
  fixture.write(r"""{"op":"nvme_namespace_id","unknown":0}""")?
  test.error_kind(linux.nvme_namespace_id(123), "linux-storage-fake")
  fixture.write(r"""{"op":"nvme_namespace_id","errno":18446744073709551615}""")?
  match linux.nvme_namespace_id(123) {
    Ok(_) => assert false, "accepted a recorded failure"
    Err(e) => assert e.errno == -1
  }
  fixture.write("{")?
  match linux.nvme_namespace_id(123) {
    Ok(_) => assert false, "accepted a truncated fixture"
    Err(e) => assert ":1: EndOfFile: unexpected end of file at line 1 column 2" in e.message
  }
  fixture.write(r"""{"op":}""")?
  match linux.nvme_namespace_id(123) {
    Ok(_) => assert false, "accepted malformed fixture JSON"
    Err(e) => assert ":1: Syntax: expected a value at line 1 column 7" in e.message
  }
}

test storage_typed_ata_and_outbound_commands { |ctx|
  let dir = test.temp_dir(ctx, name: "typed-storage")?
  let fixture = fp"{dir}/storage.jsonl"
  let sense = b"\x72\x00\x00\x00\x00\x00\x00\x0e\x09\x0c\x00\x00\x00\x00\x00\x00\x00\x4f\x00\xc2\x00\x50"
  let cdb = b"\x85\x06\x20\x00\xda\x00\x00\x00\x00\x00\x4f\x00\xc2\x00\xb0\x00"
  fixture.write(json.encode_lines([
    {op: "sg_io", cdb: cdb.base64(), status: 2, sense: sense.base64()},
    {op: "sg_io", cdb: "Kg==", direction: "to_device", data_out: "IQ==", status: 1},
    {op: "nvme_admin", opcode: 9, direction: "to_device", data_out: "IQ==", result: 8},
  ])?)?
  test.linux_fake(ctx, {storage_fixture: fixture})?
  let smart = linux.ata_smart_status(123)?
  assert smart.passed and smart.lba_mid == 79 and smart.lba_high == 194
  let scsi = linux.sg_io_command(123, b"\x2a", data: b"!")?
  assert scsi.status == 1
  assert linux.nvme_admin_command(123, 9, data: b"!")?.result == 8
}
