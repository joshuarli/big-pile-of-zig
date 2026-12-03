pure recovered(outcome: Result[Str]) { outcome ?? { |recovered| recovered.message } }
proc failed() -> Result[Str] { fail "broken" }
print ${recovered(Ok("ready"))}
print ${recovered(failed())}
