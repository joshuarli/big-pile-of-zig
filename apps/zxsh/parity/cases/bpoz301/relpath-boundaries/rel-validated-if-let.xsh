let computed=p"share/doc"
let described=if let known is RelPath=computed {known.normalize().display()} else {"outside"}
print $described
