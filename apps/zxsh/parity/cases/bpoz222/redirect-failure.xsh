let result = spawn run /bin/echo unreachable > missing/parent/log
test.error_kind(result, "redirection")
