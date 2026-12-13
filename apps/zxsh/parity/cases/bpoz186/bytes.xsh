let chunks = run.stream --bytes /bin/sh -c "printf '\\377'"
for chunk in chunks { print ${chunk == b"\xff"} }
