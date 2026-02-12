from unittest.mock import patch

from django.test import TestCase, override_settings

from .inference import ProviderUnavailable, model_options
from .models import Conversation, CustomUser, Message


@override_settings(KAI_BACKEND_TOKEN="internal-test-token", GEMINI_API_KEY="mock-key")
class AssistantAPITests(TestCase):
    def setUp(self):
        self.alex = CustomUser.objects.create(username="alex", email="alex@example.test")
        self.sam = CustomUser.objects.create(username="sam", email="sam@example.test")
        self.conversation = Conversation.objects.create(user=self.alex, title="Private")
        Message.objects.create(conversation=self.conversation, role="user", content="Private note")
        Message.objects.create(conversation=self.conversation, role="assistant", content="Noted")
        self.authorization = {"Authorization": "Bearer internal-test-token"}

    def identity(self, user):
        return {**self.authorization, "X-Kai-User-Id": str(user.id)}

    def test_direct_requests_cannot_read_history_or_place_calls(self):
        headers = {"X-Kai-User-Id": str(self.alex.id)}
        self.assertEqual(self.client.get("/api/history/", headers=headers).status_code, 401)
        with patch("core.views.Client") as twilio:
            response = self.client.post(
                "/api/start-call/", {"phone": "+919876543210"},
                content_type="application/json", headers=headers,
            )
        self.assertEqual(response.status_code, 401)
        twilio.assert_not_called()

    def test_history_is_scoped_to_the_authenticated_user(self):
        response = self.client.get("/api/history/", {"user_id": self.alex.id}, headers=self.identity(self.sam))
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), [])
        response = self.client.get("/api/history/", headers=self.identity(self.alex))
        self.assertEqual(response.json()[0]["messages"][0]["content"], "Private note")

    def test_chat_rejects_a_conversation_owned_by_another_user(self):
        with patch("core.views.generate_reply") as generate:
            response = self.client.post(
                "/api/chat/",
                {"conversation_id": self.conversation.id, "user_id": self.alex.id, "message": "Test"},
                content_type="application/json", headers=self.identity(self.sam),
            )
        self.assertEqual(response.status_code, 404)
        generate.assert_not_called()

    def test_chat_includes_previous_messages_and_saves_the_new_turn(self):
        with patch("core.views.generate_reply", return_value="New response") as generate:
            response = self.client.post(
                "/api/chat/", {"conversation_id": self.conversation.id, "message": "Follow up"},
                content_type="application/json", headers=self.identity(self.alex),
            )
        self.assertEqual(response.status_code, 200)
        contents = generate.call_args.args[2]
        self.assertEqual([item["role"] for item in contents], ["user", "assistant", "user"])
        self.assertEqual(contents[0]["content"], "Private note")
        self.assertEqual(self.conversation.messages.count(), 4)

    def test_failed_generation_does_not_create_a_conversation(self):
        with patch("core.views.generate_reply", side_effect=RuntimeError):
            response = self.client.post(
                "/api/chat/", {"message": "Unanswered"},
                content_type="application/json", headers=self.identity(self.sam),
            )
        self.assertEqual(response.status_code, 502)
        self.assertFalse(self.sam.conversations.exists())

    @override_settings(KAI_CALL_ALLOWED_EMAILS={"alex@example.test"})
    def test_call_is_restricted_to_allowed_accounts(self):
        with patch("core.views.Client") as twilio:
            response = self.client.post(
                "/api/start-call/", {"phone": "+919876543210"},
                content_type="application/json", headers=self.identity(self.sam),
            )
        self.assertEqual(response.status_code, 403)
        twilio.assert_not_called()

    @override_settings(ELEVEN_WEBHOOK_TOKEN="webhook-token")
    def test_voice_webhook_rejects_unauthenticated_requests(self):
        with patch("core.views.ollama_reply") as generate:
            response = self.client.post(
                "/api/webhook/elevenlabs/",
                {"type": "transcription.completed", "data": {"transcript": "Test"}},
                content_type="application/json",
            )
        self.assertEqual(response.status_code, 401)
        generate.assert_not_called()


    def post_in_account(self, path, body, user=None):
        return self.client.post(
            f"/api/{path}/", body,
            content_type="application/json", headers=self.identity(user or self.alex),
        )

    def test_local_login_uses_a_separate_reserved_account(self):
        first = self.client.post(
            "/api/sync-user/", {"local": True},
            content_type="application/json", headers=self.authorization,
        )
        second = self.client.post(
            "/api/sync-user/", {"local": True},
            content_type="application/json", headers=self.authorization,
        )
        self.assertEqual(first.json(), second.json())
        profile = CustomUser.objects.get(pk=first.json()["user_id"])
        self.assertFalse(profile.is_google_account)
        self.assertTrue(profile.memory_enabled)
        attempted_google_account = self.client.post(
            "/api/sync-user/", {"email": profile.email},
            content_type="application/json", headers=self.authorization,
        )
        self.assertEqual(attempted_google_account.status_code, 400)

    def test_ollama_is_default_without_falling_back_to_the_cloud(self):
        with patch("core.inference.ollama_reply", side_effect=ProviderUnavailable("Start Ollama.")) as local, \
             patch("core.inference.gemini_reply") as cloud:
            response = self.post_in_account("chat", {"message": "Hello"})
        self.assertEqual(response.status_code, 503)
        local.assert_called_once()
        cloud.assert_not_called()

    def test_nondefault_installed_model_is_selectable(self):
        with patch("core.inference.installed_models", return_value=["llama3.1:8b", "gemma3:4b"]):
            options = model_options(self.alex)
        self.assertEqual(options["default"], "ollama:llama3.1:8b")
        self.assertIn("ollama:gemma3:4b", {item["id"] for item in options["options"]})
        with patch("core.inference.ollama_reply", return_value="Local reply") as local:
            response = self.post_in_account("chat", {"message": "Hello", "model": "ollama:gemma3:4b"})
        self.assertEqual(response.status_code, 200)
        self.assertEqual(local.call_args.args[0], "gemma3:4b")

    def test_cross_chat_memory_is_private_to_the_account_and_can_be_disabled(self):
        self.alex.memories.create(text="Alex prefers espresso.")
        self.sam.memories.create(text="Sam prefers mint tea.")
        with patch("core.inference.ollama_reply", return_value="Reply") as local:
            response = self.post_in_account("chat", {"message": "About the private note"})
            self.assertEqual(response.status_code, 200)
            context = local.call_args.args[1][1]["content"]
            self.assertIn("Alex prefers espresso.", context)
            self.assertIn("Private note", context)
            self.assertNotIn("mint tea", context)
        self.post_in_account("memory", {"action": "toggle", "enabled": False})
        with patch("core.inference.ollama_reply", return_value="Reply") as local:
            self.post_in_account("chat", {"message": "About the private note"})
            self.assertEqual([item["role"] for item in local.call_args.args[1]], ["system", "user"])
            self.assertIn("You are Kai", local.call_args.args[1][0]["content"])

    def test_cloud_selection_excludes_saved_and_recalled_memory(self):
        self.alex.memories.create(text="Private saved fact.")
        with patch("core.inference.gemini_reply", return_value="Cloud reply") as cloud:
            response = self.post_in_account("chat", {
                "message": "About that private note", "model": "gemini:gemini-3.6-flash",
            })
        self.assertEqual(response.status_code, 200)
        messages = cloud.call_args.args[2]
        self.assertEqual([item["role"] for item in messages], ["system", "user"])
        self.assertIn("You are Kai", messages[0]["content"])
        self.assertEqual(messages[-1]["content"], "About that private note")

    def test_preferred_name_follows_the_account_across_models_with_cloud_sharing(self):
        self.alex.memories.create(text="Alex prefers concise updates.")
        self.sam.memories.create(text="Sam has a different preference.")
        with patch("core.inference.ollama_reply", return_value="Hi, Alex.") as local, \
             patch("core.inference.gemini_reply", return_value="You're Alex.") as cloud:
            response = self.post_in_account("chat", {"message": "My name is Alex."})
            self.assertEqual(response.json()["preferred_name"], "Alex")
            self.assertEqual(self.post_in_account("memory", {"action": "share", "enabled": True}).status_code, 200)
            question = {"message": "What is my name and private note?"}
            self.post_in_account("chat", {**question, "model": "ollama:another-model"})
            local_context = local.call_args.args[1][1]["content"]
            self.assertIn('"preferred_name": "Alex"', local_context)
            self.assertIn("Private note", local_context)

            self.post_in_account("chat", {**question, "model": "gemini:gemini-3.6-flash"})
            cloud_context = cloud.call_args.args[2][1]["content"]
            self.assertIn('"preferred_name": "Alex"', cloud_context)
            self.assertIn("Alex prefers concise updates.", cloud_context)
            self.assertNotIn("Sam has a different preference", cloud_context)
            self.assertNotIn("Private note", cloud_context)
            self.assertNotIn("related_past_messages", cloud_context)

            self.post_in_account("memory", {"action": "toggle", "enabled": False})
            self.post_in_account("chat", {**question, "model": "gemini:gemini-3.6-flash"})
            self.assertEqual(len(cloud.call_args.args[2]), 2)

    def test_user_can_edit_and_clear_their_preferred_name(self):
        response = self.post_in_account("memory", {"action": "name", "text": "  Álex  "})
        self.assertEqual(response.json()["preferredName"], "Álex")
        self.assertEqual(self.post_in_account("memory", {"action": "name", "text": "two\nlines"}).status_code, 400)
        self.assertEqual(self.post_in_account("memory", {"action": "name", "text": ""}).json()["preferredName"], "")

    def test_user_connection_keys_are_encrypted_and_owned(self):
        response = self.post_in_account("connections", {
            "action": "save", "provider": "anthropic", "model": "claude-example",
            "apiKey": "test-api-key",
        })
        self.assertEqual(response.status_code, 200)
        self.assertNotIn("test-api-key", response.content.decode())
        connection = self.alex.model_connections.get()
        self.assertNotIn("test-api-key", connection.encrypted_key)
        selection = {"message": "Hello", "model": f"connection:{connection.id}"}
        with patch("core.inference.anthropic_reply", return_value="Connected reply") as cloud:
            self.assertEqual(self.post_in_account("chat", selection, self.sam).status_code, 503)
            cloud.assert_not_called()
            self.assertEqual(self.post_in_account("chat", selection).status_code, 200)
            self.assertEqual(cloud.call_args.args[:2], ("claude-example", "test-api-key"))

    def test_local_account_can_add_its_openai_compatible_server(self):
        body = {
            "action": "save", "provider": "compatible", "model": "local-model",
            "baseUrl": "http://127.0.0.1:1234/v1",
        }
        self.assertEqual(self.post_in_account("connections", body).status_code, 400)
        local = CustomUser.objects.create(username="local", email="local@kai.invalid")
        response = self.post_in_account("connections", body, local)
        self.assertEqual(response.status_code, 200)
        self.assertTrue(response.json()["connections"][0]["local"])


    def test_conversation_actions_are_scoped_to_owner(self):
        payload = {"action": "rename", "conversation_id": self.conversation.id, "title": " Renamed "}
        self.assertEqual(self.post_in_account("conversation", payload, self.sam).status_code, 404)
        response = self.post_in_account("conversation", payload)
        self.assertEqual(response.json(), {"title": "Renamed"})
        delete = {"action": "delete", "conversation_id": self.conversation.id}
        self.assertEqual(self.post_in_account("conversation", delete, self.sam).status_code, 404)
        self.assertEqual(self.post_in_account("conversation", delete).json(), {"deleted": True})
        self.assertFalse(self.alex.conversations.exists())
        self.assertFalse(Message.objects.filter(conversation_id=self.conversation.id).exists())
