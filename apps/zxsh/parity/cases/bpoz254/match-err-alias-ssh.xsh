proc t() {
  match ssh.connect({}) {
    Ok(_) => print "ok"
    Err(.Options {certainty, ..} as error) => print f"{certainty} {ssh.certainty(error)}"
    Err(other) => print $other.message
  }
}
t()
