# Kai – An Intelligent AI Assistant 🤖

Kai is a personal assistant with local model inference, cross-chat memory, and optional cloud and Google integrations.
The web chat supports typed requests and uses a separate voice agent for outbound phone calls.

---

## 📌 Project Overview

**Project Title:** Kai – An Intelligent AI Assistant  
**Developer:** Muhammad Shayaan Ali  
**University:** Sharda University  
**Course:** B.Tech – Computer Science  
**Academic Year:** 2025–2026  

Kai acts as a personal AI assistant that understands natural language commands and performs real-world actions such as:
- Scheduling meetings
- Viewing Google Calendar events
- Fetching Google Contacts
- Initiating phone calls using AI voice agents
- Conversational chat using large language models

---

## 🚀 Key Features

- 🔐 Google OAuth Authentication  
- 💬 Ollama chat with a model picker and optional cloud model connections
- 📅 Google Calendar event creation from chat
- 📇 API routes for Google Contacts and calendar listing and deletion
- 📞 AI-Powered Calling System  
  - Twilio for phone connectivity  
  - ElevenLabs Agent for real-time voice conversation  
- 🧠 Natural Language Understanding  
- 🗂 Conversation history and local cross-chat memory
- 🌐 Cloudflare Tunnel for secure webhooks  

---

## 🧠 System Architecture
Frontend (Next.js)
|
| REST API
↓
Backend (Django)
|
| AI / External Services
↓

| Gemini AI        | ElevenLabs Voice Agent     |
| Google Calendar  | Google Contacts            |
| Twilio Calling   | SQLite / PostgreSQL        |

---

## 🛠️ Tech Stack

### Frontend
- Next.js (App Router)
- TypeScript
- Tailwind CSS
- NextAuth (Google OAuth)

### Backend
- Django
- SQLite by default, with PostgreSQL support

### AI & Integrations
- Ollama by default, with optional Gemini, OpenAI, Anthropic, and OpenAI-compatible APIs
- ElevenLabs Conversational AI
- Twilio (Calling)
- Google Calendar API
- Google People API

### Infrastructure
- Cloudflare Tunnel
- REST APIs
- Webhooks

---

## 📂 Project Structure
frontend/
│── src/
│   ├── app/
│   │   ├── api/
│   │   │   ├── auth/
│   │   │   ├── calendar/
│   │   │   ├── contacts/
│   │   ├── components/
│   │   │   ├── ChatBox.tsx
│   │   │   ├── Message.tsx
│   │   │   ├── Sidebar.tsx
│   ├── lib/
│   ├── hooks/
│   ├── types/
│
backend/
│── core/
│   ├── views.py
│   ├── models.py
│   ├── urls.py
│── kai_backend/
│   ├── settings.py
│   ├── urls.py
│── manage.py
---

## Local setup

Use Python 3.12, Node.js 20.9 or newer, and [Ollama](https://docs.ollama.com/). Start Ollama locally and install a model. Kai defaults to `llama3.1:8b`. The picker discovers other installed models. For an Ollama server with cloud features disabled, start it with `OLLAMA_NO_CLOUD=1 ollama serve`.

```sh
ollama pull llama3.1:8b
```

For optional Google sign-in and Calendar or Contacts access, enable the Calendar and People APIs in Google Cloud and register `http://localhost:3000/api/auth/callback/google` as an authorized redirect for a web OAuth client. Put that client's ID and secret in the frontend environment.

Copy the environment templates and fill in the settings before starting either server.

```sh
cp .env.example backend/.env
cp frontend/.env.example frontend/.env.local
```

Generate independent values for `DJANGO_SECRET_KEY`, `NEXTAUTH_SECRET` and `KAI_BACKEND_TOKEN` using `python -c 'import secrets; print(secrets.token_urlsafe(48))'`. Use the same backend token in both files. Generate a separate `KAI_LOCAL_PASSWORD` of at least 24 characters for the local account. Set `OLLAMA_MODEL` if you prefer a different default. Set the optional PostgreSQL variables in `backend/.env` to reconnect to an existing database.

Start Django in one terminal.

```sh
cd backend
python -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
python manage.py migrate
python manage.py runserver 127.0.0.1:8000
```

Start Next.js in another terminal.

```sh
cd frontend
npm ci
npm run dev -- --hostname 127.0.0.1
```

Open the web app at `http://localhost:3000` and unlock it with your local passphrase. A Google account and API keys are optional for local chat. Open **Calendar** or **Contacts** and choose **Connect Google** to keep your local chats while granting access. Direct Google sign-in from the login page uses a separate chat history.

Calendar shows upcoming events on your primary calendar and lets you create, edit timed events, and delete events. Contacts is read-only and searches Google Contacts by name, email, or phone. From chat, try **Show my calendar**, **Schedule a team meeting tomorrow at 3 PM**, or **Find Maya in my contacts**.

On macOS, ask the native app to **Open Calculator** or **Close Calculator**, or name another installed app. Kai brings a window forward when opening. Closing asks macOS to quit the app and lets it show any save prompts. Under **App Launcher**, use **Browse Apps** for a bundle saved outside the standard application folders. Website launcher links use the native Kai app to open the requested application.

Click **Kai** in the macOS menu bar while the app is running to open quick chat below the notch. The panel uses the same account, selected model, and chat as the main window. Press **Return** to send, **Shift-Return** for a new line, or **Escape** to hide the panel.

### Sending messages

Sign in with Google in the website or Mac app. The Mac app opens the system browser for approval and shows a one-time code. Local unlock remains available as an offline option. Google and local sign-ins use separate chat profiles.

Open **Messages**, or use chat phrases such as `Email maya@example.com: I'll send it tomorrow` and `WhatsApp +919876543210: See you at 5`. You can look up names with Google Contacts, or enter an email address or international phone number directly. Review the recipient, subject where applicable, and exact text before sending.

- **Gmail.** Enable the Gmail API in the Google Cloud project used by Kai. Then choose **Connect Gmail** and grant permission to send email. This permission is requested separately from Calendar and Contacts. If you granted it while using the browser, sign back into the Mac app to get the updated permissions there.
- **WhatsApp.** Choose **Link WhatsApp** from the website and scan the code shown by the official WhatsApp Web page. Kai keeps a dedicated Chrome profile owned by the Kai account that links it. Removing this profile from Kai clears the local linking data. Remove the device in WhatsApp on your phone if you also want to revoke the link there.

The Mac app can review and send after these accounts are connected. The WhatsApp browser profile is stored separately from Kai's SQLite database.

### Models and memory

Use the **Model** picker to switch between local and connected cloud models. The last selection is remembered in that browser for your account. Kai starts with Ollama and never falls back to a cloud provider. Under **Manage model connections**, select a provider, paste an API key, and enter the model ID. OpenAI-compatible providers use a base URL ending at their API version or prefix, for example `https://openrouter.ai/api/v1`. A local account can enter its own compatible server. Google-signed-in accounts can use compatible URLs enabled through `KAI_COMPATIBLE_BASE_URLS`. Managed Gemini and OpenAI models can also be defined in `backend/.env`. API keys are encrypted using the Django secret and are not returned to the browser. Re-enter keys if you rotate that secret.

Kai keeps its name and personality across models. Memory is enabled automatically and belongs to your Kai account. Say **My name is …** or set the name Kai should use under **Memory**. Tell Kai **Remember that …** or save a note in the same panel. Local models can use saved notes and relevant excerpts from other chats. Use **Share my name and saved notes with cloud models** to include your name and recent saved notes when you choose a cloud model. Cloud models always receive the current thread. Past-chat excerpts stay local. Turning memory off pauses recall and keeps your saved chats and notes.

Calling requires Twilio credentials, an ElevenLabs agent ID, and an email in `KAI_CALL_ALLOWED_EMAILS`. Enter `Call` followed by the phone number. The configured agent determines what is said on the call. The optional voice webhook requires a separate `ELEVEN_WEBHOOK_TOKEN` sent in the provider's Authorization header.

For a public deployment, use HTTPS, set `DJANGO_SECURE_COOKIES=1`, restrict `DJANGO_ALLOWED_HOSTS`, and keep the backend and its shared token private. Replace the historical hard-coded Django key and database password if either was reused in a deployment.

### Native macOS app

The SwiftUI app shares the local web server, its SQLite chats and memory, and the existing model connections. Keep the Django and Next.js servers running, then build and launch Kai from the repository root.

```sh
./macos/build-app.sh
open macos/dist/Kai.app
```

SwiftUI requires macOS 15 or later. Sign in with the same local passphrase. Google sign-in and calendar workflows are available through **Open Web Integrations** in the app’s toolbar. The desktop app retains its own local model selection.
