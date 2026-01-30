from django.db import models
from django.contrib.auth.models import AbstractUser

class CustomUser(AbstractUser):
    email = models.EmailField(unique=True)
    is_google_account = models.BooleanField(default=False)
    memory_enabled = models.BooleanField(default=True)
    preferred_name = models.CharField(max_length=80, blank=True)
    share_memory_with_cloud = models.BooleanField(default=False)

    def __str__(self):
        return self.username or self.email


class Conversation(models.Model):
    user = models.ForeignKey(CustomUser, on_delete=models.CASCADE, related_name="conversations")
    title = models.CharField(max_length=255, default="New Chat")
    created_at = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"{self.user.email} - {self.title}"


class Message(models.Model):
    conversation = models.ForeignKey(Conversation, on_delete=models.CASCADE, related_name="messages")
    role = models.CharField(max_length=20, choices=[("user", "User"), ("assistant", "Assistant")])
    content = models.TextField()
    timestamp = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"{self.role}: {self.content[:30]}"



class Memory(models.Model):
    user = models.ForeignKey(CustomUser, on_delete=models.CASCADE, related_name="memories")
    text = models.CharField(max_length=400)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["user", "text"], name="unique_user_memory"),
        ]


class ModelConnection(models.Model):
    user = models.ForeignKey(CustomUser, on_delete=models.CASCADE, related_name="model_connections")
    provider = models.CharField(max_length=20)
    label = models.CharField(max_length=80)
    model = models.CharField(max_length=150)
    base_url = models.URLField(max_length=300, blank=True)
    encrypted_key = models.TextField(blank=True)
