# Keel Mobile Privacy Policy

**Last updated:** 29 December 2026

**Developer:** Oliver Mikkola (moesystems.com)

Keel Mobile is a local AI agent for iPhone and iPad. Privacy is the core design of the app: your models, chats, files, memory and voice dictation run directly on your device. Information leaves it only through the optional features in section 2, or when you save or share something yourself.

## 1. Data We Do Not Collect

Keel Mobile does **not** collect, track, sell or share personal data, analytics, advertising identifiers, crash telemetry or prompt logs.

- There is no Keel user account.
- There is no Keel cloud model or silent cloud fallback.
- Your conversations, attached files, generated files, custom instructions, saved memory facts, Decide documents and generated images stay stored locally on your device in Apple's protected app storage.
- Your chats are left out of iCloud and computer backups of your device. Some small settings, such as your list of dictation words, can be part of those backups.

### Chat backup files

If your version of Keel has **Customize → Back up chats**, you can save a copy of your chats to a file. Keel makes this file only when you ask, and you choose where to save it.

- **What is in it:** your chats and the photos attached to them, projects and their files, the facts Keel remembers and your standing instructions. Chats can include information Keel looked up for you, such as contact details or calendar events.
- **What is not in it:** models, sign-ins, connectors, and the pictures and videos Keel made.
- **The file is not encrypted.** Anyone who can open it can read your chats. Keep it somewhere private.
- Keel does not send the file to us. If you save it in iCloud Drive or another cloud folder, that service stores it under its own privacy policy.

## 2. Optional Network Features (Only When You Choose Them)

Keel Mobile makes network requests **only** when you initiate or approve an optional feature:

- **Downloading models (Hugging Face):** When you download a catalog model, check trending models or import a model link, your device connects directly to Hugging Face (`huggingface.co` and its download servers). Image models and the narration voice come from there too.
- **Reading a linked web page (`read_url`):** Only opens a link that you wrote in the chat, or one that came back from a search you approved in that chat. Keel does not ask again before opening such a link. The website sees the request like any other visit, including your IP address.
- **Web search (`web_search`) & Wikipedia (`wikipedia`):** Optional. Web search works out of the box with DuckDuckGo or uses your own Brave Search API key (kept in iOS Keychain) if you add one; Wikipedia uses Wikimedia's public API. Keel always asks your explicit approval for the exact query before sending it.
- **Weather (`weather`) & Apple Maps (`maps_search`):** Optional. Weather queries Open-Meteo and place searches query Apple Maps (`MKLocalSearch`), only after you approve the exact location or query. Keel does not ask for or use your device's location.
- **GitHub connection:** Optional. Connects to GitHub by signing in, or with a personal access token you enter. Signing in, and renewing that sign-in, goes through a small server that we run on Cloudflare. It passes your GitHub tokens to your device and does not store them. Tokens are kept in iOS Keychain on your device. Reading repositories, committing branches and opening pull requests happen directly between your device and GitHub. Keel publishes changes only when you tell it to in the app.
- **MCP Connectors (e.g., Notion, Linear, Jira, Sentry, Context7, DeepWiki, Hugging Face, Microsoft Learn, or custom):** Optional. Connects directly from your device to the third-party service you choose, using OAuth or a token you provide (stored in iOS Keychain). What Keel sends to a service can include text from your chat. Keel asks before it uses a tool that can change something, unless you chose "Always allow" for that tool. Tools that the service marks as read-only can run without asking. If the chat holds private data from your device or another service together with text from outside, such as a web page, Keel asks every time.
- **Shortcuts:** Optional. Keel can run only the shortcuts you list in Customize, and asks before every run. It passes the text shown to you to Apple's Shortcuts app and reads the result. What the shortcut does with that text depends on the shortcut.
- **Apple Image Playground:** Optional. Some picture styles use Apple's Image Playground. Your description, and a starting photo if you add one, go to Apple's system feature. Depending on your iOS version, Apple may make the picture on its own servers (Private Cloud Compute) instead of on your device. Apple's privacy terms apply.
- **Paired computer gateway (Advanced):** Optional. Connects only to a computer or gateway you explicitly pair via QR code or address. Messages you send in a computer session go to that computer, and its own settings decide which model answers.

Each third-party service you choose to connect is governed by that service's own privacy policy.

## 3. Permissions on Your Device

Keel Mobile requests device permissions only when you use the corresponding feature:

- **Camera & Photo Library:** To attach photos or short clips for OCR or on-device vision models, to scan a document into a chat (its pages are read as text on your device), to scan a QR code to pair your computer, as a starting image for Apple Image Playground, or to save generated videos and carousel images to your Photos when you tap Save. Photos, scans, and imported clips are processed on your device, except a starting image you give to Apple Image Playground (see section 2).
- **Calendar & Reminders:** Only if you turn on the Calendar & Reminders tools in Customize. Keel reads upcoming events and incomplete reminders, and adds one only after you approve it.
- **Contacts:** Used by two separate settings in Customize, both off until you turn them on. Keel never changes a contact.
  - **Contacts search:** Keel looks up names, phone numbers, email addresses and companies of up to 10 people that match what a chat asks for. The lookup happens on your device. The result becomes part of that chat, so it is also in a backup file you save, and could be included in a later search or connector request in that chat, under the approval rules in section 2.
  - **Expect names from Contacts (dictation):** From version 1.2. When you start dictating, Keel reads first names from your contacts and gives up to 100 expected words, including your own list, to Apple's on-device speech recognition, so that it spells names correctly. Keel does not save these names or send them anywhere.
- **Clipboard:** Only when you ask about something you copied. iOS asks you to allow each paste.
- **Microphone & Speech Recognition:** For offline on-device dictation, voice chat, and speech in recordings and clips you attach (`SFSpeechRecognizer` with on-device recognition required). Audio never leaves your device.
- **Notifications:** Only if you schedule a reminder task (local notification; runs on-device only when you tap it).
- **Local Network:** Only if you pair a computer via QR code or enter a local gateway address under Connections → Advanced → Pair a computer.

## 4. Deleting Your Data

You can delete individual chats, projects, memory facts, downloaded models, generated images or saved connections inside the app at any time. Uninstalling Keel Mobile removes its chats, files, models and settings from your device.

Two things can remain after you uninstall:

- **Saved sign-ins.** iOS can keep Keychain items, such as access tokens and API keys, after an app is removed. To delete them, disconnect your services and remove saved keys in Keel before you uninstall.
- **Files you saved outside Keel,** such as chat backups, exports and pictures in Photos. Delete these where you saved them.

## 5. Beta Testing (TestFlight)

If you test Keel Mobile through TestFlight, Apple automatically collects crash
logs and usage information and shares them with the developer, along with any
feedback you submit. The developer can use this information to troubleshoot and
improve Keel. See [Apple’s TestFlight privacy notice](https://www.apple.com/legal/privacy/data/en/test-flight/).

## 6. Contact

If you have questions about this privacy policy, contact Oliver Mikkola via [moesystems.com](https://moesystems.com).
