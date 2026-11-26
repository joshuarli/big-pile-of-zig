"""Server-side tlsfuzzer conversations for the tls.tls12.Client.

tlsfuzzer's upstream scripts drive clients under test from the client side of
the connection. Here the roles are reversed: the Python side is an
independently implemented TLS 1.2 server built from tlsfuzzer/tlslite-ng
messages, and the Zig binary under test is the client. Every conversation is
executed by tlsfuzzer's Runner, so message matching, handshake hashes, record
keys and Finished verification are the framework's, not this file's.
"""

from __future__ import annotations

import os
import socket
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

from tlsfuzzer.expect import (
    ExpectApplicationData,
    ExpectChangeCipherSpec,
    ExpectClose,
    ExpectFinished,
    ExpectHandshake,
)
from tlsfuzzer.messages import (
    AlertGenerator,
    ApplicationDataGenerator,
    ChangeCipherSpecGenerator,
    Command,
    FinishedGenerator,
    HandshakeProtocolMessageGenerator,
    RawMessageGenerator,
)
from tlsfuzzer.runner import Runner
from tlslite.api import X509, X509CertChain, parsePEMKey
from tlslite.bufferedsocket import BufferedSocket
from tlslite.constants import (
    AlertDescription,
    AlertLevel,
    CertificateType,
    CipherSuite,
    ContentType,
    ECCurveType,
    ExtensionType,
    GroupName,
    HandshakeType,
    SignatureAlgorithm,
    SignatureScheme,
)
from tlslite.defragmenter import Defragmenter
from tlslite.extensions import (
    ALPNExtension,
    ECPointFormatsExtension,
    RenegotiationInfoExtension,
    SupportedGroupsExtension,
    TLSExtension,
)
from tlslite.keyexchange import ECDHKeyExchange
from tlslite.mathtls import calc_key
from tlslite.messages import Certificate as TlsCertificate
from tlslite.messages import (
    ClientHello,
    ClientKeyExchange,
    ServerHello,
    ServerHelloDone,
    ServerKeyExchange,
)
from tlslite.messagesocket import MessageSocket
from tlslite.utils.codec import Parser
from tlslite.utils.cryptomath import getRandomBytes

CLIENT_BIN = Path(__file__).resolve().parent.parent / "zig-out" / "bin" / "tls12_conformance_client"

TLS13 = (3, 3)


@dataclass(frozen=True)
class Conversation:
    """A named tlsfuzzer conversation and the client mode it exercises."""

    name: str
    suite: int
    curve: int
    signature_scheme: tuple[int, int]
    mode: str
    expectation: str = ""
    expect_output: tuple[str, ...] = ()
    omit_ems: bool = False
    downgrade: bool = False
    skip_reason: str = ""


CONVERSATIONS = (
    Conversation(
        "TLS 1.2 ECDHE-ECDSA AES-128-GCM application data",
        CipherSuite.TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256,
        GroupName.secp256r1,
        SignatureScheme.ecdsa_secp256r1_sha256,
        "exchange",
        expect_output=("[tls12-conformance] app=pong",),
    ),
    Conversation(
        "TLS 1.2 ECDHE-ECDSA AES-256-GCM SHA384 application data",
        CipherSuite.TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384,
        GroupName.secp384r1,
        SignatureScheme.ecdsa_secp384r1_sha384,
        "exchange",
        expect_output=("[tls12-conformance] app=pong",),
    ),
    Conversation(
        "TLS 1.2 ECDHE-ECDSA ChaCha20-Poly1305 application data",
        CipherSuite.TLS_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256,
        GroupName.secp256r1,
        SignatureScheme.ecdsa_secp256r1_sha256,
        "exchange",
        expect_output=("[tls12-conformance] app=pong",),
        skip_reason=(
            "tlslite-ng 02d1506 uses a 12-byte ChaCha20 IV for TLS 1.2 "
            "suites; RFC 7905 requires a 4-byte fixed IV plus an 8-byte "
            "explicit nonce, which the client implements"
        ),
    ),
    Conversation(
        "TLS 1.2 post-handshake HelloRequest refused",
        CipherSuite.TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256,
        GroupName.secp256r1,
        SignatureScheme.ecdsa_secp256r1_sha256,
        "renegotiation",
        expect_output=("[tls12-conformance] renegotiation=no_renegotiation",),
    ),
    Conversation(
        "TLS 1.2 downgrade sentinel rejected",
        CipherSuite.TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256,
        GroupName.secp256r1,
        SignatureScheme.ecdsa_secp256r1_sha256,
        "expect-error",
        expectation="ProtocolVersion",
        expect_output=("[tls12-conformance] error=ProtocolVersion",),
        downgrade=True,
    ),
    Conversation(
        "TLS 1.2 missing extended master secret rejected",
        CipherSuite.TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256,
        GroupName.secp256r1,
        SignatureScheme.ecdsa_secp256r1_sha256,
        "expect-error",
        expectation="ExtendedMasterSecretRequired",
        expect_output=("[tls12-conformance] error=ExtendedMasterSecretRequired",),
        omit_ems=True,
    ),
)


class Listen(Command):
    """Accept the client under test and expose the socket to tlsfuzzer."""

    def __init__(self, mode: str, expectation: str):
        super().__init__()
        self.mode = mode
        self.expectation = expectation
        self.proc: subprocess.Popen | None = None
        self.output_path: Path | None = None
        self.listener: socket.socket | None = None

    def process(self, state) -> None:
        listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        listener.settimeout(5)
        listener.bind(("127.0.0.1", 0))
        listener.listen(1)
        self.listener = listener
        port = listener.getsockname()[1]

        descriptor, path = tempfile.mkstemp(prefix="tls12-conformance-", suffix=".log")
        self.output_path = Path(path)
        try:
            self.proc = subprocess.Popen(
                [
                    str(CLIENT_BIN),
                    "127.0.0.1",
                    str(port),
                    self.mode,
                    self.expectation,
                ],
                stdout=descriptor,
                stderr=subprocess.STDOUT,
            )
        except BaseException:
            self.output_path.unlink(missing_ok=True)
            self.output_path = None
            raise
        finally:
            os.close(descriptor)
        conn, _ = listener.accept()
        conn.settimeout(5)
        conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)

        defragmenter = Defragmenter()
        defragmenter.add_static_size(ContentType.alert, 2)
        defragmenter.add_static_size(ContentType.change_cipher_spec, 1)
        defragmenter.add_dynamic_size(ContentType.handshake, 1, 3)
        state.msg_sock = MessageSocket(BufferedSocket(conn), defragmenter)
        state.msg_sock.version = TLS13
        state.client = False

    def output_text(self) -> str:
        if self.output_path is None:
            return ""
        return self.output_path.read_bytes().decode("utf-8", errors="replace")

    def cleanup(self) -> None:
        if self.listener is not None:
            self.listener.close()
            self.listener = None
        if self.proc is not None:
            if self.proc.poll() is None:
                self.proc.terminate()
                try:
                    self.proc.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    self.proc.kill()
                    self.proc.wait()
            else:
                self.proc.wait()
            self.proc = None
        if self.output_path is not None:
            self.output_path.unlink(missing_ok=True)
            self.output_path = None


class ReadPlaintextAlert(Command):
    """Read the exact plaintext alert record the client sends on refusal."""

    def __init__(self, level: int, description: int):
        super().__init__()
        self.expected = bytearray([ContentType.alert, 3, 3, 0, 2, level, description])

    def process(self, state) -> None:
        data = bytearray()
        while len(data) < len(self.expected):
            chunk = state.msg_sock.sock.recv(len(self.expected) - len(data))
            if not chunk:
                raise AssertionError(f"client closed before alert: {bytes(data)!r}")
            data += chunk
        if data != self.expected:
            raise AssertionError(f"alert record {bytes(data)!r} != {bytes(self.expected)!r}")


class CheckClient(Command):
    """Fail a conversation unless the client finished with the expected result."""

    def __init__(self, listener: Listen, expect_output: tuple[str, ...]):
        super().__init__()
        self.listener = listener
        self.expect_output = expect_output

    def process(self, state) -> None:
        proc = self.listener.proc
        if proc is None:
            raise AssertionError("client process missing")
        try:
            returncode = proc.wait(timeout=5)
        except subprocess.TimeoutExpired as exc:
            raise AssertionError(f"client did not exit: {self.listener.output_text()!r}") from exc
        output = self.listener.output_text()
        if returncode != 0:
            raise AssertionError(f"client exited {returncode}: {output!r}")
        for expected in self.expect_output:
            if expected not in output:
                raise AssertionError(f"client output {output!r} lacks {expected!r}")


class ExpectClientHello(ExpectHandshake):
    """Parse the client's first flight and install the negotiated suite."""

    def __init__(self, suite: int):
        super().__init__(ContentType.handshake, HandshakeType.client_hello)
        self.suite = suite

    def process(self, state, msg) -> None:
        assert msg.contentType == ContentType.handshake
        parser = Parser(msg.write())
        assert parser.get(1) == HandshakeType.client_hello
        hello = ClientHello().parse(parser)

        assert hello.client_version == TLS13
        assert CipherSuite.TLS_EMPTY_RENEGOTIATION_INFO_SCSV in hello.cipher_suites
        assert self.suite in hello.cipher_suites
        assert hello.getExtension(ExtensionType.extended_master_secret) is not None
        renegotiation = hello.getExtension(ExtensionType.renegotiation_info)
        assert renegotiation is not None
        assert renegotiation.renegotiated_connection == bytearray(0)
        groups = hello.getExtension(ExtensionType.supported_groups)
        assert groups is not None
        assert GroupName.secp256r1 in groups.groups
        formats = hello.getExtension(ExtensionType.ec_point_formats)
        assert formats is not None
        assert 0 in formats.formats
        alpn = hello.getExtension(ExtensionType.alpn)
        assert alpn is not None
        assert bytearray(b"http/1.1") in alpn.protocol_names

        state.client_random = hello.random
        state.cipher = self.suite
        state.version = TLS13
        state.handshake_messages.append(hello)
        state.handshake_hashes.update(msg.write())


class ServerHelloGenerator(HandshakeProtocolMessageGenerator):
    """Send a TLS 1.2 ServerHello with the recorded extensions."""

    def __init__(self, random: bytearray, extensions: list, suite: int):
        super().__init__()
        self.random = random
        self.extensions = extensions
        self.suite = suite

    def generate(self, state):
        state.server_random = bytearray(self.random)
        message = ServerHello().create(
            TLS13,
            bytearray(self.random),
            bytearray(0),
            self.suite,
            extensions=self.extensions,
        )
        self.msg = message
        return message


class CertificateGenerator(HandshakeProtocolMessageGenerator):
    """Send the generated test certificate chain."""

    def __init__(self, cert_chain: X509CertChain):
        super().__init__()
        self.cert_chain = cert_chain

    def generate(self, state):
        message = TlsCertificate(CertificateType.x509, TLS13).create(self.cert_chain)
        self.msg = message
        return message


class ServerKeyExchangeGenerator(HandshakeProtocolMessageGenerator):
    """Send an ECDHE_SIGN ServerKeyExchange signed by the certificate key."""

    def __init__(self, group: int, scheme: tuple[int, int], signing_key):
        super().__init__()
        self.group = group
        self.scheme = scheme
        self.signing_key = signing_key

    def generate(self, state):
        kex = ECDHKeyExchange(self.group, TLS13)
        private = kex.get_random_private_key()
        point = kex.calc_public_value(private, "uncompressed")
        message = ServerKeyExchange(state.cipher, TLS13)
        message.createECDH(ECCurveType.named_curve, named_curve=self.group, point=point)
        message.hashAlg, message.signAlg = self.scheme
        message.signAlg = SignatureAlgorithm.ecdsa
        hash_bytes = message.hash(state.client_random, state.server_random)
        hash_bytes = hash_bytes[: private.curve.baselen]
        message.signature = self.signing_key.sign(hash_bytes, hashAlg=self._hash_name)
        state.ecdh_private = private
        state.ecdh_group = self.group
        self.msg = message
        return message

    @property
    def _hash_name(self) -> str:
        return "sha384" if self.scheme[0] == 5 else "sha256"


class ServerHelloDoneGenerator(HandshakeProtocolMessageGenerator):
    """Send an empty ServerHelloDone."""

    def generate(self, state):
        message = ServerHelloDone().create()
        self.msg = message
        return message


class ExpectClientKeyExchange(ExpectHandshake):
    """Verify the client ECDHE share and install server-role record keys."""

    def __init__(self):
        super().__init__(ContentType.handshake, HandshakeType.client_key_exchange)

    def process(self, state, msg) -> None:
        assert msg.contentType == ContentType.handshake
        parser = Parser(msg.write())
        assert parser.get(1) == HandshakeType.client_key_exchange
        cke = ClientKeyExchange(state.cipher, state.version).parse(parser)

        kex = ECDHKeyExchange(state.ecdh_group, TLS13)
        premaster = kex.calc_shared_key(state.ecdh_private, cke.ecdh_Yc, {"uncompressed"})
        state.handshake_messages.append(cke)
        state.handshake_hashes.update(msg.write())
        state.key["premaster_secret"] = premaster

        # RFC 7627 §3 — the EMS session hash stops at ClientKeyExchange.
        state.master_secret = calc_key(
            TLS13,
            premaster,
            state.cipher,
            b"extended master secret",
            state.handshake_hashes,
            output_length=48,
        )
        state.key["master_secret"] = state.master_secret
        state.extended_master_secret = True
        state.msg_sock.calcPendingStates(
            state.cipher,
            state.master_secret,
            state.client_random,
            state.server_random,
            None,
        )
        # calcPendingStates assumes the caller is the client: it assigns the
        # client write keys and the server read keys. Swap them for this role.
        sock = state.msg_sock
        sock._pendingWriteState, sock._pendingReadState = (
            sock._pendingReadState,
            sock._pendingWriteState,
        )


class ServerChangeCipherSpecGenerator(ChangeCipherSpecGenerator):
    """Switch the server write keys without recomputing the master secret."""

    def post_send(self, status) -> None:
        status.msg_sock.encryptThenMAC = status.encrypt_then_mac
        status.msg_sock.changeWriteState()


def generate_certificate(curve: str, directory: Path) -> tuple[X509CertChain, object]:
    """Generate a self-signed localhost credential with the requested curve."""
    cert_path = directory / f"cert-{curve}.pem"
    key_path = directory / f"key-{curve}.pem"
    subprocess.run(
        [
            "openssl",
            "req",
            "-x509",
            "-newkey",
            "ec",
            "-pkeyopt",
            f"ec_paramgen_curve:{curve}",
            "-keyout",
            str(key_path),
            "-out",
            str(cert_path),
            "-days",
            "1",
            "-nodes",
            "-subj",
            "/CN=localhost",
            "-addext",
            "subjectAltName=DNS:localhost",
        ],
        check=True,
        capture_output=True,
    )
    certificate = X509()
    certificate.parse(cert_path.read_text())
    signing_key = parsePEMKey(key_path.read_text(), private=True)
    return X509CertChain([certificate]), signing_key


def _server_hello_extensions(conversation: Conversation) -> list:
    if conversation.omit_ems:
        return []
    return [
        TLSExtension(extType=ExtensionType.extended_master_secret).create(bytearray(0)),
        RenegotiationInfoExtension().create(bytearray(0)),
        ECPointFormatsExtension().create([0]),
        SupportedGroupsExtension().create([conversation.curve]),
        ALPNExtension().create([bytearray(b"http/1.1")]),
    ]


def build_conversation(conversation: Conversation, credential: tuple[X509CertChain, object]):
    """Build one named tlsfuzzer conversation in server role."""
    cert_chain, signing_key = credential
    listener = Listen(conversation.mode, conversation.expectation)
    node = listener
    node = node.add_child(ExpectClientHello(conversation.suite))

    random = bytearray(getRandomBytes(32))
    if conversation.downgrade:
        random[24:] = bytearray(b"DOWNGRD\x01")
    node = node.add_child(
        ServerHelloGenerator(random, _server_hello_extensions(conversation), conversation.suite)
    )

    check = CheckClient(listener, conversation.expect_output)
    if conversation.omit_ems or conversation.downgrade:
        node.next_sibling = ExpectClose().add_child(check)
        return listener

    node = node.add_child(CertificateGenerator(cert_chain))
    node = node.add_child(
        ServerKeyExchangeGenerator(conversation.curve, conversation.signature_scheme, signing_key)
    )
    node = node.add_child(ServerHelloDoneGenerator())
    node = node.add_child(ExpectClientKeyExchange())
    node = node.add_child(ExpectChangeCipherSpec())
    node = node.add_child(ExpectFinished())
    node = node.add_child(ServerChangeCipherSpecGenerator())
    node = node.add_child(FinishedGenerator())

    if conversation.mode == "renegotiation":
        node = node.add_child(
            RawMessageGenerator(ContentType.handshake, bytearray(b"\x00\x00\x00\x00"))
        )
        node = node.add_child(
            ReadPlaintextAlert(AlertLevel.warning, AlertDescription.no_renegotiation)
        )
        node = node.add_child(ExpectClose().add_child(check))
        return listener

    node = node.add_child(ExpectApplicationData(data=bytearray(b"ping")))
    node = node.add_child(ApplicationDataGenerator(bytearray(b"pong")))
    node = node.add_child(AlertGenerator(AlertLevel.warning, AlertDescription.close_notify))
    node = node.add_child(ExpectClose().add_child(check))
    return listener


def run_conversation(conversation: Conversation, credential: tuple[X509CertChain, object]) -> str:
    """Run one conversation and return the client process output."""
    listener = build_conversation(conversation, credential)
    primary_failed = False
    try:
        Runner(listener).run()
        output = listener.output_text()
    except Exception as exc:
        primary_failed = True
        raise AssertionError(f"{exc}; client output: {listener.output_text()!r}") from exc
    finally:
        try:
            listener.cleanup()
        except Exception as cleanup_exc:
            print(f"conformance cleanup failed: {cleanup_exc}", file=sys.stderr)
            if not primary_failed:
                raise AssertionError(f"conformance cleanup failed: {cleanup_exc}") from cleanup_exc
    return output
