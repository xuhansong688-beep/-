import logging
import os
import time
from datetime import UTC, datetime
from pathlib import Path

import httpx
import jwt
from cryptography.hazmat.primitives.serialization import load_pem_private_key

from .reminders import Device, Notification, Outcome, run_due_notifications


class ApplePush:
    def __init__(self, client: httpx.Client, team: str, key_id: str, key: bytes, topic: str):
        self.client = client
        self.team = team
        self.key_id = key_id
        self.key = load_pem_private_key(key, password=None)
        self.topic = topic
        self._signed_token = ""
        self._issued = 0

    def _provider_token(self) -> str:
        issued = int(time.time())
        if issued - self._issued >= 45 * 60:
            self._signed_token = jwt.encode(
                {"iss": self.team, "iat": issued}, self.key, algorithm="ES256", headers={"kid": self.key_id},
            )
            self._issued = issued
        return self._signed_token

    def __call__(self, device: Device, notification: Notification) -> Outcome:
        host = "api.sandbox.push.apple.com" if device.environment == "development" else "api.push.apple.com"
        try:
            response = self.client.post(f"https://{host}/3/device/{device.token}", headers={
                "authorization": f"bearer {self._provider_token()}",
                "apns-topic": self.topic,
                "apns-id": notification.id,
                "apns-collapse-id": notification.id,
                "apns-push-type": "alert",
                "apns-priority": "10",
                "apns-expiration": "0",
            }, json=notification.payload)
        except (httpx.ConnectError, httpx.ConnectTimeout, httpx.PoolTimeout):
            return "retry"
        except httpx.TransportError:
            # APNs may have accepted the request. Sending it again could duplicate the alert.
            return "uncertain"
        if response.status_code == 200:
            return "sent"
        if response.status_code == 410:
            return "invalid_device"
        if response.status_code in {429, 500, 503}:
            return "retry"
        return "failed"


def main() -> None:
    logging.basicConfig(level=logging.INFO)
    logging.getLogger("httpx").setLevel(logging.WARNING)
    database_url = os.environ["JOURNAL_DATABASE_URL"]
    with httpx.Client(http2=True, timeout=8) as client:
        send = ApplePush(
            client, os.environ["APNS_TEAM_ID"], os.environ["APNS_KEY_ID"],
            Path(os.environ["APNS_KEY_FILE"]).read_bytes(), os.environ["APNS_TOPIC"],
        )
        while True:
            run_due_notifications(database_url, datetime.now(UTC), send)
            time.sleep(2)


if __name__ == "__main__":
    main()
