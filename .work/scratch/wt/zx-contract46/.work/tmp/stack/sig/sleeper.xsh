##! Deadline fixture.
## Sleeps before returning.
export proc pause() [time, error] -> Result[Int, Error] { time.sleep(300ms); 1 }
