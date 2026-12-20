let status = process.run(process.command_argv("false", ["false"]))?
print (json.encode(status.segments)?)
let missing = process.run(process.command_argv("zxsh-missing-command-segments", ["false"]))?
print (json.encode(missing.segments)?)
let pipeline = run.status true | run false
print (json.encode(pipeline.segments)?)
