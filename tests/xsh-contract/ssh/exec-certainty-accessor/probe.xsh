##! Ported from tests/xsh/ssh-connect.xsh::ssh_certainty_field_and_accessor_agree.
##! No fixture: the error of an option refusal carries the same certainty as
##! the accessor and the pure wrapper XSH uses before retry decisions.

pure certainty_of(error: SshError) -> ssh.Certainty {
  ssh.certainty(error)
}

match ssh.connect({}) {
  Ok(_) => print "unexpected connection"
  Err(.Options {certainty, ..} as error) => {
    if certainty == ssh.certainty(error) { print "agree" } else { print "disagree" }
    if certainty_of(error) == .NotSubmitted { print "pure-not-submitted" } else { print "pure-other" }
  }
  Err(other) => print f"unexpected {other.message}"
}
