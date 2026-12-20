let r: Result[Unit, ProcessError] = try { run sh -c "exit 7" }; r?
