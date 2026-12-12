# ML-DSA chain fixtures

OpenSSL 3.6.5, generated 2026-12-06. Three certificates plus the ECDSA leaf
scalar, embedded as base64 sections in `../fixtures.txtar`.

```sh
openssl genpkey -algorithm ML-DSA-65 -provparam ml-dsa.output_formats=seed-only -out root65.key
openssl req -x509 -new -key root65.key -config root.cnf -days 3650 -out root65.pem
openssl genpkey -algorithm ML-DSA-87 -provparam ml-dsa.output_formats=seed-only -out root87.key
openssl req -x509 -new -key root87.key -config root.cnf -days 3650 -out root87.pem
openssl ecparam -name prime256v1 -genkey -noout -out leaf_ec.key
openssl req -new -key leaf_ec.key -subj "/CN=localhost/O=baskingspot" -out leaf_ec.csr
openssl x509 -req -in leaf_ec.csr -CA root65.pem -CAkey root65.key -days 3650 \
    -extfile leaf-ext.cnf -out leaf_ec.pem
openssl genpkey -algorithm ML-DSA-65 -provparam ml-dsa.output_formats=seed-only -out leaf_mldsa.key
openssl req -new -key leaf_mldsa.key -subj "/CN=localhost/O=baskingspot" -out leaf_mldsa.csr
openssl x509 -req -in leaf_mldsa.csr -CA root65.pem -CAkey root65.key -days 3650 \
    -extfile leaf-ext.cnf -out leaf_mldsa.pem
```

`root.cnf` sets `basicConstraints=critical,CA:TRUE` and
`keyUsage=critical,keyCertSign,cRLSign`, with `CN=ML-DSA Test Root, O=baskingspot`
for both roots. `leaf-ext.cnf` sets `CA:FALSE`,
`keyUsage=critical,digitalSignature`, `extendedKeyUsage=serverAuth`, and
`subjectAltName=DNS:localhost`.

The 65 root and both leaves are valid 2026-12-06 through 2036-12-03. Tests
evaluate at 1_800_000_000 (2027-01-15).

The ECDSA leaf scalar (section `mldsa65_leaf_ec_scalar`) is the raw 32-byte
P-256 private key:

```sh
openssl ec -in leaf_ec.key -noout -text
```

The DER is embedded with base64 sections because `just lint-fixtures` rejects
tracked binary files.
The provider fixtures (`mldsa44_public_key`, `mldsa44_signature` and the 65
and 87 pairs) are the raw FIPS 204 public keys and pure-mode signatures over
`mldsa_message` that baskingspot/crypto commit b718b53 carries as hex files,
re-encoded here as base64 sections. Each pair was generated with OpenSSL 3.6.5
from a seed-only private key:

```sh
openssl genpkey -algorithm ML-DSA-44 -provparam ml-dsa.output_formats=seed-only -out key.pem
openssl pkey -in key.pem -pubout -outform DER
openssl pkeyutl -sign -inkey key.pem -rawin -in msg -out signature
```

The public key is the BIT STRING contents of the SubjectPublicKeyInfo.
