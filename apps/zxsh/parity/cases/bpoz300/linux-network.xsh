test socket_and_netlink_refusals { |ctx|
  guard system.uname()?.sysname == "Darwin" else {
    test.skip("macOS platform errors")
    return
  }
  test.error_kind(linux.netlink_open(16), "unsupported")
  test.error_kind(linux.recvfrom(0, 16), "unsupported")
  test.error_kind(linux.setsockopt_int(0, 1, 2, 1), "unsupported")
  let fixture = test.temp_file(ctx, name: "netlink.jsonl", contents: b"malformed")?
  test.linux_fake(ctx, {netlink_fixture: fixture})?
  test.error_kind(linux.genl_family_id("nl80211"), "unsupported")
  test.error_kind(linux.netlink_request(0, 16, 1, b""), "unsupported")
  test.linux_fake(ctx, {network_replay: fixture})?
  test.error_kind(linux.netlink_open(16), "linux-netlink-replay")
  test.error_kind(linux.netlink_route_request(16, 1, b"", 100), "linux-netlink-replay")
  test.error_kind(linux.network_dump(), "linux-netlink-replay")
  test.error_kind(linux.getpeername(0), "unsupported")
  let child = test.run_xsh(ctx, r"""match linux.network_dump() {
  Err(e) => assert e.message == "network replay is Linux-only"
  Ok(_) => assert false, "accepted ordered network replay"
}""")?
  assert child.success, child.stderr
}

test network_fake_answers_and_logs { |ctx|
  let dir = test.temp_dir(ctx, name: "network")?
  let log = fp"{dir}/calls.jsonl"
  test.linux_fake(ctx, {log: log})?
  let dump = linux.network_dump()?
  assert dump.state == "complete"
  assert dump.enumeration_succeeded
  assert dump.links[0].name == "eth0"
  assert dump.addresses[0].local == "192.0.2.10"
  assert dump.routes[0].gateway == "192.0.2.1"
  assert dump.rules[0].table == 254
  assert dump.issues.is_empty()
  linux.link_up("eth0")?
  linux.link_down("eth0")?
  linux.flush_ipv4_addresses("eth0")?
  linux.set_ipv4_address("eth0", "192.0.2.10", "255.255.255.0")?
  linux.add_default_ipv4_route("192.0.2.1", "eth0")?
  linux.del_default_ipv4_route("192.0.2.1", "eth0")?
  let lines = log.read_lines()?
  assert lines.len() == 7
  assert lines[0] == r"""{"op":"network_dump"}"""
  assert lines[1] == r"""{"interface":"eth0","op":"link_up"}"""
  assert lines[2] == r"""{"iface":"eth0","op":"link_down"}"""
  assert lines[3] == r"""{"iface":"eth0","op":"flush_ipv4_addresses"}"""
  assert lines[4] == r"""{"address":"192.0.2.10","interface":"eth0","netmask":"255.255.255.0","op":"set_ipv4_address"}"""
  assert lines[5] == r"""{"gateway":"192.0.2.1","interface":"eth0","op":"add_default_ipv4_route"}"""
  assert lines[6] == r"""{"gateway":"192.0.2.1","interface":"eth0","op":"del_default_ipv4_route"}"""
}
