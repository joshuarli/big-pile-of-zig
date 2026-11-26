##! Ported from the ssh.exec call shape in
##! tests/xsh/ssh-exec.xsh::ssh_exec_reports_status_and_output. The static
##! probe needs no fixture and records that exec takes one command string,
##! never an argv vector the client would have to interpret.

test ssh_exec_takes_one_command_string { |ctx|
  let argv = test.expect(
    ctx,
    """
    proc run(session: SshSession) [net, error] -> Result[Unit, SshError] {
      ssh.exec(session, ["printf", "hello"], {})
    }
    """,
    status: 2,
    stderr: ["err[check.type-mismatch]"],
  )?
  assert argv.stdout == ""
}
