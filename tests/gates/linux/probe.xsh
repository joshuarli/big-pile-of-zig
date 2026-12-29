##! Native isolation control; run only inside the qualified isolated gate.
##! Exercises named abstract AF_UNIX streams; the Zig consumer separately tests anonymous socketpairs.

proc check_loopback() {
  let listener = net.listen("127.0.0.1", 0)?
  defer listener.close()
  let client = net.connect("127.0.0.1", listener.port, timeout: 5s)?
  defer client.close()
  let server = listener.accept(timeout: 5s)?
  defer server.close()
  client.send(b"peer", timeout: 5s)
  guard server.recv(4, timeout: 5s)? == b"peer" else {
    return Err(error.failure("loopback TCP exchanged the wrong bytes"))
  }
  Ok(())
}

proc check_unix() {
  let constants = linux.net_constants()
  let name = f"@bpoz-probe-{process.current_pid()?}"
  let server = linux.socket(constants.AF_UNIX, constants.SOCK_STREAM)?
  defer unix.close_fd(server)
  linux.bind(server, {family: "unix", address: name})
  linux.listen(server)
  let client = linux.socket(constants.AF_UNIX, constants.SOCK_STREAM)?
  defer unix.close_fd(client)
  linux.connect(client, linux.getsockname(server)?)
  let accepted = linux.accept(server, nonblock: true)?
  defer unix.close_fd(accepted.fd)
  guard unix.write_fd(client, b"peer")? == 4 and unix.read_fd(accepted.fd, 4)? == b"peer" else {
    return Err(error.failure("AF_UNIX exchanged the wrong bytes"))
  }
  Ok(())
}

proc probe() {
  if ! args.is_empty() {
    guard !fp"{args[0]}/marker".exists() else {
      return Err(error.failure("the denied source is visible inside the isolated namespace"))
    }
  }
  let enabled = e"BPOZ_ISOLATED_PROBE" ?? ""
  guard enabled == "1" else {
    return Err(error.failure("isolation probe requires the qualified gate opt-in"))
  }
  check_loopback()
  check_unix()
  if let Ok(connection) = net.connect("1.1.1.1", 443, timeout: 5s) {
    connection.close()
    return Err(error.failure("external TCP egress succeeded inside the isolated namespace"))
  }

  Ok(())
}

match probe() {
  Ok(_) => { print "gate linux: PASS; loopback TCP and AF_UNIX work while external TCP is unreachable" }
  Err(failure) => {
    eprint f"gate linux: FAIL; {failure.message}"
    exit 1
  }
}
