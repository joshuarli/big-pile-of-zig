"""tlsfuzzer conversations that drive the tls.tls12.Client as the peer under test."""

import pytest
from tlslite.constants import GroupName

from src.tlsfuzzer_client import CONVERSATIONS, Conversation, generate_certificate, run_conversation


@pytest.fixture(scope="session")
def credentials(tmp_path_factory):
    directory = tmp_path_factory.mktemp("tls12-client-certs")
    return {
        "secp256r1": generate_certificate("P-256", directory),
        "secp384r1": generate_certificate("P-384", directory),
    }


@pytest.mark.parametrize("conversation", CONVERSATIONS, ids=lambda case: case.name)
def test_tlsfuzzer_client_conversation(conversation: Conversation, credentials) -> None:
    if conversation.skip_reason:
        pytest.skip(conversation.skip_reason)
    curve = GroupName.toStr(conversation.curve)
    output = run_conversation(conversation, credentials[curve])
    assert "[tls12-conformance] connected 127.0.0.1:" in output
