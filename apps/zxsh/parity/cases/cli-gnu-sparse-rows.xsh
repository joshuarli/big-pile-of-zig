# Origin: GNU stop options return before required operands are assigned at 2c92eebef
const schema = {gnu: {}, quit: {form: "-q", default: false, stop: true}, one: {form: "ONE"}}
let stopped = cli.parse(["-q"], schema)?
let complete = cli.parse(["left"], schema)?
[stopped, complete] |> table.print()
[complete, stopped] |> table.print(columns: ["one", "quit"])
