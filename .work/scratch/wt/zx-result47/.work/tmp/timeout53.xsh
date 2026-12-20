test test_process_timeout_errors {
  let command = process.command_argv("sh", ["sh", "-c", "sleep 1"], timeout: 10ms)
  match process.run(command) {
    Err(ProcessError.Timeout {message: message}) => assert "timed out" in message
    Err(is Timeout) => test.fail("timeout facet without nominal variant")
    Err(error) => test.fail(f"unexpected process error: {error.message}")
    Ok(_) => test.fail("timed-out process succeeded")
  }
}
