let host = env.get("XINFRA_FIXTURE_A_HOST")?
let port = env.get("XINFRA_FIXTURE_A_PORT")?.parse_int()?
let user = env.get("XINFRA_FIXTURE_USER")?
let key = env.get("XINFRA_FIXTURE_KEY")?
let host_key = env.get("XINFRA_FIXTURE_A_HOST_KEY")?
let options = {host: host, port: port, user: user, key: fp"{key}", host_key: host_key, timeout_ms: 10000}
with session = ssh.connect(options)? {
    let codes = [1, 2, 3, 4] |> par-map(jobs: 4) { |n|
        match ssh.exec(session, f"exit {n}", {timeout_ms: 5000}) {
            Ok(result) => if result.exit_code == n { n } else { -1 },
            Err(.Busy {..}) => 0,
            Err(_) => -1,
        }
    }
    assert (codes |> where { |code| code < 0 } |> count()) == 0
    assert (codes |> where { |code| code > 0 } |> count()) > 0
    assert ssh.exec(session, "true", {})?.exit_code == 0
}
print "shared session remained usable"
