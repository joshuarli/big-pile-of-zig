##! Ported from tests/xsh/ssh-session.xsh::ssh_session_cannot_be_built_from_a_record and
##! ssh_session_cannot_be_shown_or_read_as_a_record. No fixture is needed:
##! the checker refuses to forge or inspect a session capability.

test ssh_session_handle_is_opaque { |ctx|
  let forged = test.expect(
    ctx,
    """
    proc forge() [net, error] -> Result[Unit, SshError] {
      ssh.close({token: "0123456789abcdef"})
    }
    """,
    status: 2,
    stderr: ["err[check.type-mismatch]", "`SshSession` is an opaque runtime capability"],
  )?
  assert forged.stdout == ""
  let displayed = test.expect(
    ctx,
    """
    proc show(session: SshSession) [net, error] {
      print (f"{session}")
    }
    """,
    status: 2,
    stderr: ["err[check.display-conversion]", "`SshSession`"],
  )?
  assert displayed.stdout == ""
  let read = test.expect(
    ctx,
    """
    proc show(session: SshSession) [net, error] {
      print (session.token)
    }
    """,
    status: 2,
    stderr: ["err[check.field-access]", "field access requires a record-like value"],
  )?
  assert read.stdout == ""
}
