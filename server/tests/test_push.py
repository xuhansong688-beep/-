import json

import httpx
import jwt
from cryptography.hazmat.primitives.asymmetric.ec import SECP256R1, generate_private_key
from cryptography.hazmat.primitives.serialization import Encoding, NoEncryption, PrivateFormat

from journal.push import ApplePush
from journal.reminders import Device, Notification


def test_apns_request_uses_private_preview_and_stable_id():
    notification = Notification("cf0a6d11-bde7-461d-b79e-1ea551cbd4ba", "memo", "memo-record")
    private_key = generate_private_key(SECP256R1())
    key = private_key.private_bytes(Encoding.PEM, PrivateFormat.PKCS8, NoEncryption())

    def receive(request):
        assert request.url.host == "api.sandbox.push.apple.com"
        assert request.url.path == "/3/device/aabb"
        assert request.headers["apns-id"] == notification.id
        assert request.headers["apns-topic"] == "com.daynote.daynote"
        assert request.headers["apns-push-type"] == "alert"
        token = request.headers["authorization"].split()[1]
        claims = jwt.decode(token, private_key.public_key(), algorithms=["ES256"])
        assert claims["iss"] == "TEST_TEAM"
        assert json.loads(request.content) == {
            "aps": {"alert": {"title": "日记与备忘", "body": "你有一条提醒。"}, "sound": "default"},
            "kind": "memo",
            "record_id": "memo-record",
        }
        return httpx.Response(200)

    with httpx.Client(transport=httpx.MockTransport(receive), http2=True) as client:
        provider = ApplePush(client, "TEST_TEAM", "TEST_KEY", key, "com.daynote.daynote")
        assert provider(Device("aabb", "development"), notification) == "sent"
