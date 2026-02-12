from django.urls import path

from . import views

urlpatterns = [
    path("sync-user/", views.sync_user),
    path("chat/", views.chat),
    path("history/", views.get_history),
    path("conversation/", views.update_conversation),
    path("providers/", views.providers),
    path("memory/", views.memory),
    path("connections/", views.connections),
    path("start-call/", views.start_call),
    path("webhook/elevenlabs/", views.elevenlabs_webhook),
]
