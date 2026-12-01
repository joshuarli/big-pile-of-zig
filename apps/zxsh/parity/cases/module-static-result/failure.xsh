use service
type Api = module { export proc refuse() [error] -> Result[Unit, Error] }
let api: Api = service
api.refuse()?
