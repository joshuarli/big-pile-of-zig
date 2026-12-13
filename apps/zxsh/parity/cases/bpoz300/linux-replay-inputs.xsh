pure errno_of(result: Result[Any, Error]) -> Int {
  if let Err(failure) = result { return failure.errno ?? -1 }
  0
}

pure encode(lines: List[Any]) -> Result[Str, Error] { json.encode_lines(lines) }

test erases_fixture_inputs_and_storage_results { |ctx|
  let fixture = test.temp_file(ctx, name: "input.jsonl", contents: b"")?
  fixture.write(encode([
    {op: "sg_io", cdb: "AA==", direction: "from_device", data_len: 1, data: "AQ=="},
    {op: "sg_io", cdb: "Eg==", errno: 5},
  ])?)?
  test.linux_fake(ctx, {storage_fixture: fixture})?
  assert linux.sg_io_command(123, b"\x00", 1)?.data == b"\x01"
  assert errno_of(linux.sg_io(123, b"\x12")) == 5
  assert encode([{op: "netlink_request", replies: []}, {op: "event", group: 3}])? ==
    "{\"op\":\"netlink_request\",\"replies\":[]}\n{\"group\":3,\"op\":\"event\"}\n"
}
