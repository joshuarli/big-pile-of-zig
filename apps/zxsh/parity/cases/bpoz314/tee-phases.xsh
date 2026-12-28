use support.uu

pure numbered_input(count: Int) -> Bytes {
  bytes.from_text([f"{i}\n" for i in range(1, count + 1)].join(""))
}

# Wait for the temporary reader to close before exec so stdout is already
# broken. The reader exits only after the writer's open has returned, because
# macOS sh does not restart a FIFO open interrupted by SIGCHLD. Shell status preserves signal deaths as well as ordinary exits.
proc broken_stdout(s: uu.Scene, args: List[Str], input: Bytes, idle = false) [fs, process, env, error, time, io] -> Result[uu.Ran] {
  let setup_start = time.now()
  uu.mkfifo(s, "broken-stdout")
  let words = uu.argv(s, "tee", [fp"{word}" for word in args])?
  let setup = if idle {
    uu.mkfifo(s, "idle-input")
    r"""exec 3<>idle-input; (exec 4<broken-stdout; read -r _ <&4) & reader=$!; exec 4>broken-stdout; echo >&4; wait "$reader"; exec "$@" <idle-input >&4 """
  } else {
    r"""printf "before-reader\n" > phase-fifo; (exec 4<broken-stdout; read -r _ <&4) & reader=$!; exec 4>broken-stdout; printf "writer-open\n" >> phase-fifo; echo >&4; wait "$reader"; printf "reader-closed\n" >> phase-fifo; exec "$@" >&4 """
  }
  let out = uu.at(s, "capture-out")
  let err = uu.at(s, "capture-err")
  let plan = process.command_argv(p"/bin/sh", [p"sh", p"-c", fp"{setup}", p"sh"].extend(words), s.root, {}, input, out, err, timeout: if idle { 1s } else { 10s })
  let run_start = time.now()
  eprint f"phase setup_ms={run_start - setup_start}"
  let outcome = process.run(plan)
  let run_end = time.now()
  eprint f"phase process_run_ms={run_end - run_start}"
  let status = outcome?
  Ok({util: "tee", args: args, status: status.shell_code()?, stdout: out.read_bytes()?, stderr: err.read_bytes()?})
}

proc check_file(s: uu.Scene, name: Str, input: Bytes, short = false) [fs, error] {
  assert uu.file_exists(s, name)?
  let actual = uu.read(s, name)?
  if short {
    assert actual.len() < input.len()
    assert input.starts_with(actual)
  } else {
    assert actual == input
  }
  Ok()
}

# origin: uutils test_tee::linux_only::test_pipe_error_warn_nopipe_3
test test_uu_tee_linux_only_pipe_error_warn_nopipe_3 { |ctx|
  let s = uu.scene(ctx)?
  let input_start = time.now()
  let input = numbered_input(100000)
  eprint f"phase input_ms={time.now() - input_start} bytes={input.len()}"
  let r = broken_stdout(s, ["--output-error=warn-nopipe", "tee_file_out_a"], input)?
  uu.succeeds(r)
  uu.no_stderr(r)
  let check_start = time.now()
  check_file(s, "tee_file_out_a", input, short: false)
  eprint f"phase check_ms={time.now() - check_start} status={r.status} stderr_bytes={r.stderr.len()}"
}

