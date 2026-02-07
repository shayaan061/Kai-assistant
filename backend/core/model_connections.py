import base64
import hashlib
import hmac
import ipaddress
from urllib.parse import urlsplit

from cryptography.fernet import Fernet
from django.conf import settings
from django.core.exceptions import ValidationError

TYPES = {
    "openai": "OpenAI",
    "gemini": "Gemini",
    "anthropic": "Anthropic",
    "compatible": "OpenAI-compatible",
}


def credentials_cipher():
    key = hmac.digest(settings.SECRET_KEY.encode(), b"kai/model-connections/v1", hashlib.sha256)
    return Fernet(base64.urlsafe_b64encode(key))


def is_local_account(user):
    return user.email == "local@kai.invalid" and not user.is_google_account


def is_loopback(hostname):
    try:
        return hostname == "localhost" or ipaddress.ip_address(hostname).is_loopback
    except ValueError:
        return False


def validate_base_url(user, value):
    try:
        url = urlsplit(value)
        local = is_loopback(url.hostname)
        port = url.port
    except ValueError as error:
        raise ValidationError("Enter a valid API base URL.") from error

    if (not url.hostname or url.username or url.password or url.query or url.fragment
            or len(value) > 300 or url.scheme not in ("http", "https")):
        raise ValidationError("Enter an API base URL with no credentials, query, or fragment.")
    if url.scheme == "http" and not local:
        raise ValidationError("Remote API endpoints must use HTTPS.")

    endpoint = url.geturl().rstrip("/")
    if not is_local_account(user) and endpoint not in settings.KAI_COMPATIBLE_BASE_URLS:
        raise ValidationError("This endpoint is not enabled for your account.")
    if url.scheme == "https" and not local and port not in (None, 443):
        raise ValidationError("Use port 443 for remote API endpoints.")
    return endpoint


def connection_choices(user):
    return [
        {
            "id": connection.id,
            "provider": connection.provider,
            "label": connection.label,
            "model": connection.model,
            "baseUrl": connection.base_url,
            "hasKey": bool(connection.encrypted_key),
            "local": connection.provider == "compatible"
                     and is_loopback(urlsplit(connection.base_url).hostname),
        }
        for connection in user.model_connections.order_by("id")
    ]
