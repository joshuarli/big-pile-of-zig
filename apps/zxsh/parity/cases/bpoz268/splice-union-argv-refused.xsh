let argv: List[Union[Str, Bytes]] = ["echo", b"raw"]
let output = run.text @argv
print $output
