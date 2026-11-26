##! Ported from tests/xsh/ssh-connect.xsh::ssh_certainty_displays_as_its_wire_string.
##! No fixture is contacted: option admission fails before a connection opens.

match ssh.connect({}) {
  Ok(_) => print "unexpected connection"
  Err(error) => {
    print f"{ssh.certainty(error)}"
    print f"certainty {ssh.certainty(error)}"
  }
}
