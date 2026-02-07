from urllib.parse import urlsplit

import httpx
from cryptography.fernet import InvalidToken
from django.conf import settings
from django.core.exceptions import ValidationError
from google import genai
from google.genai import types

from .memory import memory_context
from .model_connections import TYPES, credentials_cipher, is_loopback, validate_base_url


KAI_IDENTITY = {
    "role": "system",
    "content": (
        "You are Kai, the personal assistant in the Kai app. If asked your name, say Kai. "
        "That identity stays the same when the user switches the underlying model. "
        "Be warm, direct, and practical. Start with the answer or the next useful action, "
        "and keep casual replies short. Use context you actually have about the user "
        "where it helps, without repeating their personal details unnecessarily. "
        "If asked what you know about them, describe only information present in the current "
        "conversation or account context. If a detail is missing, say you don't have it available. "
        "Kai has account memory, so do not claim the app cannot remember across conversations. "
        "Kai can read Google Calendar and look up Google Contacts after the user connects Google. "
        "When discussing these features, distinguish what Kai supports from whether Google is "
        "connected or any specific data has been retrieved. "
        "The Kai app handles local app launches separately from chat. If a launch request is "
        "passed to you without an app result, do not say the app opened. Point the user to App Launcher. "
        "Never claim an app action was performed or data was saved unless the app confirmed it."
    ),
}


class ProviderUnavailable(Exception):
    pass


def ollama_url():
    url = urlsplit(settings.OLLAMA_URL)
    if (not is_loopback(url.hostname) or url.scheme != "http" or url.username or url.password
            or url.path not in ("", "/") or url.query or url.fragment):
        raise ProviderUnavailable("Set OLLAMA_URL to a local Ollama server.")
    return url.geturl().rstrip("/")


def installed_models(client, url):
    try:
        response = client.get(f"{url}/api/tags", timeout=3)
        response.raise_for_status()
    except httpx.HTTPError as error:
        raise ProviderUnavailable("Start Ollama to use local models.") from error
    names = []
    for item in response.json().get("models", []):
        name = item.get("name", "")
        if name and "cloud" not in name.casefold() and not (item.get("remote_host") or item.get("remote_model")):
            names.append(name)
    return sorted(set(names))


def cloud_models():
    return {
        provider: models for provider, models in (
            ("gemini", settings.GEMINI_MODELS if settings.GEMINI_API_KEY else []),
            ("openai", settings.OPENAI_MODELS if settings.OPENAI_API_KEY else []),
        ) if models
    }


def model_options(user):
    local_error = ""
    try:
        with httpx.Client(trust_env=False) as client:
            installed = installed_models(client, ollama_url())
        if not installed:
            local_error = "Install an Ollama model to start chatting locally."
    except (ProviderUnavailable, ValueError) as error:
        installed = []
        local_error = str(error) if isinstance(error, ProviderUnavailable) else "Ollama returned invalid model data."

    local = [settings.OLLAMA_MODEL, *[model for model in installed if model != settings.OLLAMA_MODEL]]
    options = [
        {"id": f"ollama:{model}", "label": f"Ollama · {model}", "local": True,
         "available": model in installed}
        for model in local
    ]
    options += [
        {"id": f"{provider}:{model}", "label": f"{TYPES[provider]} · {model}", "local": False,
         "available": True}
        for provider, models in cloud_models().items()
        for model in models
    ]
    options += [
        {"id": f"connection:{connection.id}", "label": f"{connection.label} · {connection.model}",
         "local": connection.provider == "compatible"
                  and is_loopback(urlsplit(connection.base_url).hostname),
         "available": True}
        for connection in user.model_connections.order_by("id")
    ]
    default = next((option["id"] for option in options if option["local"] and option["available"]), options[0]["id"])
    return {"options": options, "default": default, "localError": local_error}


def ollama_reply(model, messages):
    url = ollama_url()
    with httpx.Client(trust_env=False, timeout=110) as client:
        if model not in installed_models(client, url):
            raise ProviderUnavailable(f"Install the local Ollama model {model}.")
        response = client.post(f"{url}/api/chat", json={
            "model": model,
            "messages": messages,
            "stream": False,
        })
        response.raise_for_status()
    return response.json()["message"]["content"]


def gemini_reply(model, api_key, messages):
    instructions = "\n".join(item["content"] for item in messages if item["role"] == "system")
    contents = [
        types.Content(
            role="model" if item["role"] == "assistant" else "user",
            parts=[types.Part.from_text(text=item["content"])],
        )
        for item in messages if item["role"] != "system"
    ]
    with genai.Client(
        api_key=api_key, http_options=types.HttpOptions(timeout=110_000)
    ) as client:
        response = client.models.generate_content(
            model=model,
            contents=contents,
            config=types.GenerateContentConfig(system_instruction=instructions or None),
        )
    return response.text


def openai_reply(model, api_key, messages):
    response = httpx.post(
        "https://api.openai.com/v1/responses",
        headers={"Authorization": f"Bearer {api_key}"},
        json={"model": model, "input": messages, "store": False},
        timeout=110,
    )
    response.raise_for_status()
    return "\n".join(
        part["text"]
        for item in response.json().get("output", []) if item.get("type") == "message"
        for part in item.get("content", []) if part.get("type") == "output_text"
    )


def anthropic_reply(model, api_key, messages):
    payload = {
        "model": model, "max_tokens": 1024,
        "messages": [item for item in messages if item["role"] != "system"],
    }
    system = "\n".join(item["content"] for item in messages if item["role"] == "system")
    if system:
        payload["system"] = system
    response = httpx.post(
        "https://api.anthropic.com/v1/messages",
        headers={"x-api-key": api_key, "anthropic-version": "2023-06-01"},
        json=payload, timeout=110,
    )
    response.raise_for_status()
    return "\n".join(
        block["text"] for block in response.json().get("content", []) if block.get("type") == "text"
    )


def compatible_reply(endpoint, model, api_key, messages):
    headers = {"Authorization": f"Bearer {api_key}"} if api_key else {}
    with httpx.Client(trust_env=False, timeout=110) as client:
        response = client.post(
            f"{endpoint}/chat/completions", headers=headers,
            json={"model": model, "messages": messages},
        )
        response.raise_for_status()
    return response.json()["choices"][0]["message"]["content"]


def generate_reply(user, selection, messages, conversation=None):
    def with_context(*, local):
        memory = memory_context(user, messages[-1]["content"], conversation, local=local)
        return [KAI_IDENTITY, *([memory] if memory else []), *messages]

    provider, _, model = selection.partition(":")
    if provider == "ollama" and model:
        reply = ollama_reply(model, with_context(local=True))
    else:
        endpoint = ""
        if provider == "connection" and model.isascii() and model.isdecimal() and len(model) <= 18:
            connection = user.model_connections.filter(pk=model).first()
            if connection is None:
                raise ProviderUnavailable("This model connection is unavailable.")
            provider, model, endpoint = connection.provider, connection.model, connection.base_url
            try:
                api_key = credentials_cipher().decrypt(connection.encrypted_key.encode()).decode() if connection.encrypted_key else ""
            except InvalidToken as error:
                raise ProviderUnavailable("Reconnect this model with your API key.") from error
        elif model in cloud_models().get(provider, []):
            api_key = {"gemini": settings.GEMINI_API_KEY, "openai": settings.OPENAI_API_KEY}[provider]
        else:
            raise ProviderUnavailable("Select an available model.")
        if provider == "compatible":
            try:
                endpoint = validate_base_url(user, endpoint)
            except ValidationError as error:
                raise ProviderUnavailable(error.messages[0]) from error
            reply = compatible_reply(
                endpoint, model, api_key, with_context(local=is_loopback(urlsplit(endpoint).hostname))
            )
        else:
            reply = {"gemini": gemini_reply, "openai": openai_reply, "anthropic": anthropic_reply}[
                provider
            ](model, api_key, with_context(local=False))

    return (reply or "").strip() or "I could not generate a response."
