pure dynamic(value: Record) -> Record { value }
let _ = cli.parse(["-q"], dynamic({gnu: {prog: "demo", status: 125}}))?
