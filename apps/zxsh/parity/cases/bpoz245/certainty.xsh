pure retry_is_safe(certainty: ssh.Certainty) -> Bool {
  match certainty {
    ssh.Certainty.NotSubmitted => true
    ssh.Certainty.Submitted => false
  }
}
pure certainty_of(error: SshError) -> ssh.Certainty {
  ssh.certainty(error)
}
match ssh.connect({host: "example.invalid"}) {
  Ok(_) => assert false, "x"
  Err(error) => {
    let certainty: ssh.Certainty = ssh.certainty(error)
    assert certainty == .NotSubmitted
    assert retry_is_safe(certainty)
    print f"certainty {certainty} {certainty_of(error)}"
    print $error.message
  }
}
proc noeff() [] -> Result[SshSession, SshError] { ssh.connect({}) }
print ${noeff() is Err(_)}
