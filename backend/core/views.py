import json
import logging
import re
from functools import wraps
from secrets import compare_digest
from uuid import uuid4

from django.conf import settings
from django.core.exceptions import ValidationError
from django.core.validators import validate_email
from django.db import transaction
from django.http import JsonResponse
from django.views.decorators.csrf import csrf_exempt
from django.views.decorators.http import require_GET, require_POST
from twilio.rest import Client

from .inference import KAI_IDENTITY, ProviderUnavailable, generate_reply, model_options, ollama_reply
from .memory import introduced_name
from .model_connections import TYPES, connection_choices, credentials_cipher, validate_base_url
from .models import Conversation, CustomUser, Message

logger = logging.getLogger(__name__)


def has_bearer(request, secret):
    authorization = request.headers.get("Authorization", "")
    return bool(secret) and compare_digest(
        authorization.encode(), f"Bearer {secret}".encode()
    )


def frontend_only(view):
    @wraps(view)
    def authorized(request, *args, **kwargs):
        if not has_bearer(request, settings.KAI_BACKEND_TOKEN):
            return JsonResponse({"error": "Authentication required."}, status=401)
        return view(request, *args, **kwargs)

    return authorized


def signed_in_user(view):
    @wraps(view)
    def authorized(request, *args, **kwargs):
        user_id = request.headers.get("X-Kai-User-Id", "")
        user = None
        if re.fullmatch(r"[1-9][0-9]{0,17}", user_id):
            user = CustomUser.objects.filter(pk=user_id, is_active=True).first()
        if user is None:
            return JsonResponse({"error": "Authentication required."}, status=401)
        return view(request, user, *args, **kwargs)

    return authorized


def json_object(request):
    try:
        data = json.loads(request.body)
    except (ValueError, UnicodeError):
        return {}
    return data if isinstance(data, dict) else {}


@csrf_exempt
@require_POST
@frontend_only
def sync_user(request):
    data = json_object(request)
    local = data.get("local") is True
    if local:
        email = "local@kai.invalid"
    else:
        email = data.get("email")
        if not isinstance(email, str):
            return JsonResponse({"error": "A valid email is required."}, status=400)
        email = email.strip().casefold()
        try:
            validate_email(email)
        except ValidationError:
            return JsonResponse({"error": "A valid email is required."}, status=400)
        if email.endswith("@kai.invalid"):
            return JsonResponse({"error": "This email domain is reserved."}, status=400)

    user = CustomUser.objects.filter(email__iexact=email).order_by("pk").first()
    if user is None:
        user, _ = CustomUser.objects.get_or_create(
            email=email,
            defaults={
                "username": f"kai-{uuid4().hex}",
                "password": "!",
                "is_google_account": not local,
            },
        )
    if not user.is_active:
        return JsonResponse({"error": "Account disabled."}, status=403)
    return JsonResponse({"user_id": user.id})


@csrf_exempt
@require_POST
@frontend_only
@signed_in_user
def start_call(request, user):
    if user.email.casefold() not in settings.KAI_CALL_ALLOWED_EMAILS:
        return JsonResponse({"error": "Calling is disabled for this account."}, status=403)

    phone = json_object(request).get("phone")
    if not isinstance(phone, str):
        return JsonResponse({"error": "A phone number is required."}, status=400)
    phone = re.sub(r"[\s()-]", "", phone)
    if re.fullmatch(r"[0-9]{10}", phone):
        phone = f"+91{phone}"
    if not re.fullmatch(r"\+[1-9][0-9]{6,14}", phone):
        return JsonResponse({"error": "Enter a phone number with its country code."}, status=400)

    if not all((
        settings.TWILIO_ACCOUNT_SID, settings.TWILIO_AUTH_TOKEN,
        settings.TWILIO_PHONE_NUMBER, settings.ELEVEN_AGENT_ID,
    )):
        return JsonResponse({"error": "Calling is not configured."}, status=503)

    try:
        client = Client(settings.TWILIO_ACCOUNT_SID, settings.TWILIO_AUTH_TOKEN)
        call = client.calls.create(
            to=phone,
            from_=settings.TWILIO_PHONE_NUMBER,
            url=f"https://api.elevenlabs.io/v1/convai/twilio/{settings.ELEVEN_AGENT_ID}",
        )
    except Exception as error:
        logger.warning("Twilio rejected the call (%s)", type(error).__name__)
        return JsonResponse({"error": "The phone provider could not start the call."}, status=502)

    return JsonResponse({"phone": phone, "sid": call.sid}, status=201)


@csrf_exempt
@require_POST
@frontend_only
@signed_in_user
def chat(request, user):
    data = json_object(request)
    message = data.get("message")
    if not isinstance(message, str) or not message.strip() or len(message) > 12000:
        return JsonResponse({"error": "Enter a message of up to 12,000 characters."}, status=400)
    message = message.strip()

    conversation = None
    conversation_id = data.get("conversation_id")
    if conversation_id is not None:
        if type(conversation_id) is not int or not 0 < conversation_id < 10**18:
            return JsonResponse({"error": "Invalid conversation."}, status=400)
        conversation = user.conversations.filter(pk=conversation_id).first()
        if conversation is None:
            return JsonResponse({"error": "Conversation not found."}, status=404)

    selection = data.get("model", f"ollama:{settings.OLLAMA_MODEL}")
    if not isinstance(selection, str) or len(selection) > 250:
        return JsonResponse({"error": "Select a valid model."}, status=400)

    previous = (
        list(conversation.messages.order_by("-id")[:20])
        if conversation is not None else []
    )
    contents = [
        {"role": item.role, "content": item.content}
        for item in reversed(previous) if item.content.strip()
    ]
    contents.append({"role": "user", "content": message})

    try:
        reply = generate_reply(user, selection, contents, conversation)
    except ProviderUnavailable as error:
        return JsonResponse({"error": str(error)}, status=503)
    except Exception as error:
        logger.warning("Model request failed (%s)", type(error).__name__)
        return JsonResponse({"error": "The selected model could not reply. Try again."}, status=502)

    saved_name = None
    with transaction.atomic():
        if conversation is None:
            conversation = Conversation.objects.create(user=user, title=message[:50])
        else:
            conversation = user.conversations.select_for_update().filter(pk=conversation.pk).first()
            if conversation is None:
                return JsonResponse({"error": "Conversation not found."}, status=404)
            if not conversation.title.strip() or conversation.title == "New Chat":
                conversation.title = message[:50]
                conversation.save(update_fields=["title"])
        Message.objects.bulk_create([
            Message(conversation=conversation, role="user", content=message),
            Message(conversation=conversation, role="assistant", content=reply),
        ])
        name = introduced_name(message) if user.memory_enabled else ""
        if name and name != user.preferred_name:
            updated = CustomUser.objects.filter(
                pk=user.pk, memory_enabled=True, preferred_name=user.preferred_name,
            ).update(preferred_name=name)
            if updated:
                saved_name = name

    return JsonResponse({
        "conversation_id": conversation.id,
        "title": conversation.title,
        "reply": reply,
        "preferred_name": saved_name,
    })


@require_GET
@frontend_only
@signed_in_user
def get_history(request, user):
    conversations = user.conversations.prefetch_related("messages").order_by("-created_at")
    return JsonResponse([
        {
            "conversation_id": conversation.id,
            "title": conversation.title.strip() or "New Chat",
            "messages": [
                {"role": item.role, "content": item.content}
                for item in sorted(conversation.messages.all(), key=lambda item: item.id)
                if item.content.strip()
            ],
        }
        for conversation in conversations
    ], safe=False)


@csrf_exempt
@require_POST
@frontend_only
@signed_in_user
def update_conversation(request, user):
    data = json_object(request)
    conversation_id = data.get("conversation_id")
    if type(conversation_id) is not int or not 0 < conversation_id < 10**18:
        return JsonResponse({"error": "Invalid conversation."}, status=400)

    conversations = user.conversations.filter(pk=conversation_id)
    action = data.get("action")
    if action == "rename":
        title = data.get("title")
        if not isinstance(title, str) or not title.strip() or len(title.strip()) > 100:
            return JsonResponse({"error": "Enter a title of up to 100 characters."}, status=400)
        title = title.strip()
        if not conversations.update(title=title):
            return JsonResponse({"error": "Conversation not found."}, status=404)
        return JsonResponse({"title": title})
    if action == "delete":
        deleted, _ = conversations.delete()
        if not deleted:
            return JsonResponse({"error": "Conversation not found."}, status=404)
        return JsonResponse({"deleted": True})
    return JsonResponse({"error": "Invalid conversation action."}, status=400)


@require_GET
@frontend_only
@signed_in_user
def providers(request, user):
    return JsonResponse(model_options(user))


@csrf_exempt
@frontend_only
@signed_in_user
def connections(request, user):
    if request.method == "GET":
        return JsonResponse({"connections": connection_choices(user)})
    if request.method != "POST":
        return JsonResponse({"error": "Invalid method."}, status=405)

    data = json_object(request)
    action = data.get("action")
    connection_id = data.get("id")
    connection = None
    if connection_id is not None:
        if type(connection_id) is not int or not 0 < connection_id < 10**18:
            return JsonResponse({"error": "Invalid connection."}, status=400)
        connection = user.model_connections.filter(pk=connection_id).first()
        if connection is None:
            return JsonResponse({"error": "Model connection not found."}, status=404)

    if action == "delete" and connection is not None:
        connection.delete()
    elif action == "save":
        provider, model, label, endpoint, key = (
            data.get(field, "") for field in ("provider", "model", "label", "baseUrl", "apiKey")
        )
        limits = ((provider, 20), (model, 150), (label, 80), (endpoint, 300), (key, 4096))
        if any(not isinstance(value, str) or len(value) > maximum for value, maximum in limits):
            return JsonResponse({"error": "Invalid connection details."}, status=400)

        if provider not in TYPES or not model.strip():
            return JsonResponse({"error": "Select a provider and enter its model ID."}, status=400)
        if provider == "compatible":
            try:
                endpoint = validate_base_url(user, endpoint.strip())
            except ValidationError as error:
                return JsonResponse({"error": error.messages[0]}, status=400)
        else:
            endpoint = ""

        if connection is None or connection.provider != provider or connection.base_url != endpoint:
            saved_key = ""
        else:
            saved_key = connection.encrypted_key
        if key.strip():
            saved_key = credentials_cipher().encrypt(key.strip().encode()).decode()
        if provider != "compatible" and not saved_key:
            return JsonResponse({"error": "Enter an API key for this provider."}, status=400)
        if connection is None:
            user.model_connections.create(
                provider=provider, label=label.strip() or TYPES[provider], model=model.strip(),
                base_url=endpoint, encrypted_key=saved_key,
            )
        else:
            connection.provider = provider
            connection.label = label.strip() or TYPES[provider]
            connection.model = model.strip()
            connection.base_url = endpoint
            connection.encrypted_key = saved_key
            connection.save(update_fields=["provider", "label", "model", "base_url", "encrypted_key"])
    else:
        return JsonResponse({"error": "Invalid connection request."}, status=400)
    return JsonResponse({"connections": connection_choices(user)})


def memory_state(user):
    return JsonResponse({
        "enabled": user.memory_enabled,
        "preferredName": user.preferred_name,
        "shareWithCloud": user.share_memory_with_cloud,
        "notes": list(user.memories.order_by("-id").values("id", "text")),
    })


@csrf_exempt
@frontend_only
@signed_in_user
def memory(request, user):
    if request.method == "GET":
        return memory_state(user)
    if request.method != "POST":
        return JsonResponse({"error": "Invalid method."}, status=405)

    data = json_object(request)
    action = data.get("action")
    if action == "save" and isinstance(data.get("text"), str):
        note = data["text"].strip()
        if not note or len(note) > 400:
            return JsonResponse({"error": "Enter a memory of up to 400 characters."}, status=400)
        user.memories.get_or_create(text=note)
    elif action == "delete" and type(data.get("id")) is int and 0 < data["id"] < 10**18:
        user.memories.filter(pk=data["id"]).delete()
    elif action == "toggle" and type(data.get("enabled")) is bool:
        user.memory_enabled = data["enabled"]
        user.save(update_fields=["memory_enabled"])
    elif action == "name" and isinstance(data.get("text"), str):
        name = data["text"].strip()
        if len(name) > 80 or (name and not name.isprintable()):
            return JsonResponse({"error": "Enter a name of up to 80 characters on one line."}, status=400)
        user.preferred_name = name
        user.save(update_fields=["preferred_name"])
    elif action == "share" and type(data.get("enabled")) is bool:
        user.share_memory_with_cloud = data["enabled"]
        user.save(update_fields=["share_memory_with_cloud"])
    else:
        return JsonResponse({"error": "Invalid memory request."}, status=400)
    return memory_state(user)


@csrf_exempt
@require_POST
def elevenlabs_webhook(request):
    if not has_bearer(request, settings.ELEVEN_WEBHOOK_TOKEN):
        return JsonResponse({"error": "Authentication required."}, status=401)

    body = json_object(request)
    event = body.get("type")
    if event == "ping":
        return JsonResponse({"pong": True})
    if event != "transcription.completed":
        return JsonResponse({"status": "ok"})

    data = body.get("data")
    transcript = data.get("transcript") if isinstance(data, dict) else None
    if not isinstance(transcript, str) or not transcript.strip():
        return JsonResponse({"error": "Transcript required."}, status=400)
    try:
        reply = ollama_reply(settings.OLLAMA_MODEL, [KAI_IDENTITY, {"role": "user", "content": transcript}])
    except Exception as error:
        logger.warning("Voice reply failed (%s)", type(error).__name__)
        return JsonResponse({"error": "Gemini could not reply."}, status=502)
    return JsonResponse({"messages": [{"type": "output_text", "text": reply}]})
