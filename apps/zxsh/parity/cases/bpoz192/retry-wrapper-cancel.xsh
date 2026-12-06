on SIGTERM [process, error] { exit 3 }
proc main() [process, error] {
  assert process.argv_words(r"""'' 'a'b"c" "escaped\$" """).context("argv-parse")? == ["", "abc", "escaped$"]
  match process.argv_words(r"a\|b") {
    Ok(_) => { assert false }
    Err(_) => {}
  }
  let argv = process.argv_words(r"""sh -c 'touch ready; kill -TERM $PPID; sleep 1; touch late'""").context("argv-parse", "failed to parse command string")?
  let command = process.command_argv(argv[0], argv)
  let status = process.run(command).context("run-failed", "failed to exec command")?
  print "unreachable"
}
