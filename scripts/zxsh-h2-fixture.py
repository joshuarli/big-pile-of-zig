import os, socket, ssl, struct, sys, threading
mode, port_file, cert, key = sys.argv[1:5]
LENGTHS = [13,23,28,28,28,28,28,28,28,24,30,28,28,30,28,28,28,28,28,28,28,28,30,28,28,28,28,28,28,28,28,28,6,10,10,12,13,6,8,11,10,10,8,11,8,6,6,6,5,5,5,6,6,6,6,6,6,6,7,8,15,6,12,10,13,6,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,8,7,8,13,19,13,14,6,15,5,6,5,6,5,6,6,6,5,7,7,6,6,6,5,6,7,6,5,5,6,7,7,7,7,7,15,11,14,13,28,20,22,20,20,22,22,22,23,22,23,23,23,23,23,24,23,24,24,22,23,24,23,23,23,23,21,22,23,22,23,23,24,22,21,20,22,22,23,23,21,23,22,22,24,21,22,23,23,21,21,22,21,23,22,23,23,20,22,22,22,23,22,22,23,26,26,20,19,22,23,22,25,26,26,26,27,27,26,24,25,19,21,26,27,27,26,27,24,21,21,26,26,28,27,27,27,20,24,20,21,22,21,21,23,22,22,25,25,24,24,26,23,26,27,26,26,27,27,27,27,27,28,27,27,27,27,27,26,30]
DECODE = dict()
code = 0
previous = 0
for length, symbol in sorted((length, symbol) for symbol, length in enumerate(LENGTHS)):
    code <<= length - previous
    previous = length
    DECODE[(length, code)] = symbol
    code += 1
STATIC = [None, (':authority', ''), (':method', 'GET'), (':method', 'POST'), (':path', '/'), (':path', '/index.html'), (':scheme', 'http'), (':scheme', 'https'), (':status', '200'), (':status', '204'), (':status', '206'), (':status', '304'), (':status', '400'), (':status', '404'), (':status', '500'), ('accept-charset', ''), ('accept-encoding', 'gzip, deflate'), ('accept-language', ''), ('accept-ranges', ''), ('accept', ''), ('access-control-allow-origin', ''), ('age', ''), ('allow', ''), ('authorization', ''), ('cache-control', ''), ('content-disposition', ''), ('content-encoding', ''), ('content-language', ''), ('content-length', ''), ('content-location', ''), ('content-range', ''), ('content-type', ''), ('cookie', ''), ('date', ''), ('etag', ''), ('expect', ''), ('expires', ''), ('from', ''), ('host', ''), ('if-match', ''), ('if-modified-since', ''), ('if-none-match', ''), ('if-range', ''), ('if-unmodified-since', ''), ('last-modified', ''), ('link', ''), ('location', ''), ('max-forwards', ''), ('proxy-authenticate', ''), ('proxy-authorization', ''), ('range', ''), ('referer', ''), ('refresh', ''), ('retry-after', ''), ('server', ''), ('set-cookie', ''), ('strict-transport-security', ''), ('transfer-encoding', ''), ('user-agent', ''), ('vary', ''), ('via', ''), ('www-authenticate', '')]
lock = threading.Lock()
connections = [0]

def huffman(data: bytes) -> str:
    out = bytearray()
    code = 0
    length = 0
    for byte in data:
        for shift in range(7, -1, -1):
            code = (code << 1) | ((byte >> shift) & 1)
            length += 1
            if (length, code) in DECODE:
                out.append(DECODE[(length, code)])
                code = 0
                length = 0
    return out.decode('latin-1')

class Hpack:
    def __init__(self) -> None:
        self.table: list[tuple[str, str]] = []

    def integer(self, data: bytes, at: int, bits: int) -> tuple[int, int]:
        mask = (1 << bits) - 1
        value = data[at] & mask
        at += 1
        if value < mask:
            return value, at
        shift = 0
        while True:
            byte = data[at]
            at += 1
            value += (byte & 127) << shift
            shift += 7
            if byte < 128:
                return value, at

    def string(self, data: bytes, at: int) -> tuple[str, int]:
        coded = data[at] & 128
        length, at = self.integer(data, at, 7)
        raw = data[at:at + length]
        return (huffman(raw) if coded else raw.decode('latin-1')), at + length

    def entry(self, index: int) -> tuple[str, str]:
        if index < len(STATIC):
            return STATIC[index]
        return self.table[index - len(STATIC)]

    def decode(self, data: bytes) -> list[tuple[str, str]]:
        fields = []
        at = 0
        while at < len(data):
            byte = data[at]
            if byte & 128:
                index, at = self.integer(data, at, 7)
                fields.append(self.entry(index))
            elif byte & 224 == 32:
                size, at = self.integer(data, at, 5)
                if not size:
                    self.table = []
            else:
                bits = 6 if byte & 64 else 4
                index, at = self.integer(data, at, bits)
                if index:
                    name = self.entry(index)[0]
                else:
                    name, at = self.string(data, at)
                value, at = self.string(data, at)
                fields.append((name, value))
                if byte & 64:
                    self.table.insert(0, (name, value))
        return fields

class H2:
    def __init__(self, sock: ssl.SSLSocket, number: int) -> None:
        self.sock = sock
        self.number = number
        self.hpack = Hpack()
        self.buffer = b''
        self.open: dict[int, str] = dict()
        self.done: list[int] = []
        self.last = 0

    def read(self, count: int) -> bytes:
        while len(self.buffer) < count:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise EOFError()
            self.buffer += chunk
        data = self.buffer[:count]
        self.buffer = self.buffer[count:]
        return data

    def frame(self, kind: int, flags: int, stream: int, payload: bytes) -> None:
        self.sock.sendall(struct.pack('>I', len(payload))[1:] + bytes([kind, flags]) + struct.pack('>I', stream) + payload)

    def head(self, stream: int, end: bool) -> None:
        self.frame(1, 4 | (1 if end else 0), stream, b'\x88')

    def body(self, stream: int, data: bytes) -> None:
        self.frame(0, 1, stream, data)

    def respond(self, stream: int, data: bytes) -> None:
        self.head(stream, False)
        self.body(stream, data)

    def next_request(self) -> tuple[int, str]:
        while not self.done:
            header = self.read(9)
            length = struct.unpack('>I', b'\0' + header[:3])[0]
            kind, flags = header[3], header[4]
            stream = struct.unpack('>I', header[5:9])[0] & 0x7fffffff
            payload = self.read(length)
            if kind == 4 and not flags & 1:
                self.frame(4, 1, 0, b'')
            elif kind == 6 and not flags & 1:
                self.frame(6, 1, 0, payload)
            elif kind == 7:
                raise EOFError()
            elif kind == 3:
                self.open.pop(stream, None)
            elif kind == 1:
                if flags & 8:
                    payload = payload[1:len(payload) - payload[0]]
                if flags & 32:
                    payload = payload[5:]
                block = payload
                while not flags & 4:
                    header = self.read(9)
                    flags = header[4] | (flags & 1)
                    block += self.read(struct.unpack('>I', b'\0' + header[:3])[0])
                fields = dict(self.hpack.decode(block))
                self.last = stream
                self.open[stream] = fields.get(':path', '')
                if flags & 1:
                    self.done.append(stream)
            elif kind == 0:
                if length:
                    self.frame(8, 0, 0, struct.pack('>I', length))
                if flags & 1 and stream in self.open:
                    self.done.append(stream)
        stream = self.done.pop(0)
        return stream, self.open.get(stream, '')

    def serve(self) -> None:
        self.read(24)
        self.frame(4, 0, 0, b'')
        if mode == 'cancel':
            return self.cancel()
        while True:
            stream, path = self.next_request()
            if path == '/stop':
                self.respond(stream, b'bye')
                os._exit(0)
            elif path == '/slow':
                self.head(stream, False)
            elif path == '/proto':
                self.respond(stream, b'h2 connection %d' % self.number)
            else:
                self.respond(stream, path.lstrip('/').encode())

    def expect(self, *paths: str) -> tuple[int, str]:
        stream, path = self.next_request()
        if path not in paths:
            raise EOFError()
        return stream, path

    def cancel(self) -> None:
        stream, path = self.expect('/warm')
        self.respond(stream, b'warm')
        first, path = self.expect('/slow', '/fast')
        second, other = self.expect(*(set(['/slow', '/fast']) - set([path])))
        slow, fast = (first, second) if path == '/slow' else (second, first)
        self.head(slow, False)
        self.respond(fast, b'fast')
        stream, path = self.expect('/later')
        self.respond(stream, b'later')
        self.frame(3, 0, slow, struct.pack('>I', 8))
        self.frame(7, 0, 0, struct.pack('>II', self.last, 0))
        while True:
            self.read(1)

def http1(sock: ssl.SSLSocket, number: int) -> None:
    reader = sock.makefile('rb')
    while True:
        line = reader.readline().decode('latin-1')
        if not line:
            return
        target = line.split(' ')[1]
        length = 0
        while True:
            field = reader.readline().decode('latin-1').strip()
            if not field:
                break
            name, _, value = field.partition(':')
            if name.lower() == 'content-length':
                length = int(value.strip())
        reader.read(length)
        if target == '/proto':
            body = b'http/1.1 connection %d' % number
        else:
            body = target.lstrip('/').encode()
        sock.sendall(b'HTTP/1.1 200 OK\r\nContent-Length: %d\r\n\r\n' % len(body) + body)
        if target == '/stop':
            os._exit(0)

def handle(raw: socket.socket, context: ssl.SSLContext) -> None:
    with lock:
        connections[0] += 1
        number = connections[0]
    try:
        sock = context.wrap_socket(raw, server_side=True)
        if sock.selected_alpn_protocol() == 'h2':
            H2(sock, number).serve()
        else:
            http1(sock, number)
    except (EOFError, OSError, ssl.SSLError):
        pass
    finally:
        raw.close()

context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(cert, key)
context.set_alpn_protocols(['h2', 'http/1.1'] if mode == 'auto' else ['h2'])
server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
server.bind(('127.0.0.1', 0))
server.listen(64)
open(port_file + '.part', 'w').write(str(server.getsockname()[1]))
os.rename(port_file + '.part', port_file)
server.settimeout(float(os.environ.get('H2_FIXTURE_IDLE', '60')))
while True:
    try:
        raw, _ = server.accept()
    except socket.timeout:
        os._exit(0)
    raw.settimeout(30)
    threading.Thread(target=handle, args=(raw, context), daemon=True).start()
