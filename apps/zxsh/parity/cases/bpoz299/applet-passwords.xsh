for algo in ["md5", "sha256", "sha512"] {
  let hashed = applet.hash_password("fixture password", algo)?
  print (hashed.starts_with("$")) (applet.verify_password("fixture password", hashed)) (applet.verify_password("wrong", hashed))
}
for algo in ["des", "unknown"] {
  if let Err(failure) = applet.hash_password("fixture password", algo) { print (failure.message) }
}
print (applet.verify_password("hello world", "$1$saltstri$z6rkjitG1.hEnBUv/zW6f0"))
print (applet.verify_password("Hello world!", "$5$saltstring$5B8vYYiY.CVt1RlTTf8KbXBH3hsxY/GNooZaBBGWEc5"))
print (applet.verify_password("Hello world!", "$6$saltstring$svn8UoSVapNtMuq1ukKS4tPQd8iKwSMHWjl/O817G3uBnIFNjnQJuesI68u4OTLiBFdcbYEdFCoEOfaS35inz1"))
print (applet.verify_password("U*U*U*U*", "CCNf8Sbh3HDfQ"))
print (applet.verify_password("fixture password", "!") == false)
let long = "0123456789012345678901234567890123456789012345678901234567890123456789"
print (applet.verify_password(long, "$5$.2AwEVvmbdI7eFI0$nI1j9mfYm63L5wSwMUkClovnN4mD5QpdUj3qzLykYT5"))
print (applet.verify_password(long, "$6$tMotLghjgTjikatY$ZXpFwCSQUtPR1wq1lyO..iimmDSBXXUjNDAgi29hjR/64hPiksAPXu8UBtJr8ti7ZODcPSGBS02Ss9WKJP7fP0"))
print (applet.verify_password("a\u{0}b", "$1$u.g/lPFb$EJWF9UKYx1MSZndIZbMdv/"))
