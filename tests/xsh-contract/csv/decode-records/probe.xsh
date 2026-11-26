print json.encode(csv.decode("name,age\nAda,37\n")?)?
print json.encode(csv.decode("name,age\nAda,37\n", headers: false)?)?
print json.encode(csv.decode("name;age\nAda;37\n", delimiter: ";")?)?
print json.encode(csv.decode("name,city\r\nAda,東京\r\n")?)?
