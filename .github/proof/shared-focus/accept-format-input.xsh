pure policy() -> List[Int] { [0,1] }
let codes = [0,1]
run.status --accept=(codes) sh --accept=[9]
run.status --accept=policy() --timeout=1s sh
let child = spawn run --timeout=1s --accept=[0,1] sh ?
let command = process.command_argv("sh", ["sh"], accept:[0,1])
