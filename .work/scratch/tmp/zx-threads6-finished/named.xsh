print ${process.threads(pid: process.current_pid()?)? |> count()}
