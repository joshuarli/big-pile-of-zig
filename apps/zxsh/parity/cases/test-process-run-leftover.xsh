# In a test, `process.run` ends with its command, not with what that leaves
# running outside its group with the test's output still open.
test test_process_run_does_not_wait_for_a_leftover [process, time, error] { |ctx|
  let script = "import os, time; os.fork() and os._exit(0); os.setsid(); time.sleep(20)"
  let started = time.monotonic()?
  let ran = process.run(process.command_argv("python3", ["python3", "-c", script]))?
  assert ran.ok
  assert time.monotonic()? - started < 10000000000
}
