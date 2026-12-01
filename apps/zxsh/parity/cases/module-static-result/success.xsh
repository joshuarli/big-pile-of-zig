use service
type Api = module {
  export proc echo(value: Str) [] -> Result[Str, Error],
  export proc done() [] -> Result[Unit, Error]
}
let api: Api = service
api.done()?
print ${api.echo("result")?}
