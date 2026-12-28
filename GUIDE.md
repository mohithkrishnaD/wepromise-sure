# Sure Personal Finance — 100% Air-Gapped Local Guide (Windows Laptop + Phone)

This repository has been audited and hardened for **private, personal, local-only use**:
* **Zero telemetry / analytics / crash reporting:** PostHog, Sentry, Logtail, Skylight, Langfuse, OpenTelemetry OTLP, and mobile `upgrader` have been stripped or disabled.
* **100% Air-Gapped by default:** `lib/air_gap_policy.rb` + `config/initializers/00_air_gap.rb` (`NetHttpAirGapGuard`) block all outbound `Net::HTTP` connections to the public internet unless you explicitly set `ALLOW_EXTERNAL_NETWORK=true`. Loopback, Docker-internal services (like local `ollama`), and private LAN/Tailscale IPs remain allowed.
* **Strict Browser CSP:** `config/initializers/content_security_policy.rb` blocks third-party scripts, frames, and external image/font wildcards.
* **No background phone-home jobs:** Automatic institution logo fetching, GitHub release checks, and default market-data/bank syncs are disabled.

---

## 1. How Laptop & Phone Integrate (Including Flutter Mobile)

Your **laptop** is your private home server (holding your PostgreSQL database, Redis queue, and uploaded receipts/files inside Docker volumes). Both your laptop UI and your phone connect **directly to your laptop over your private network**—never through any cloud server.

```text
+-------------------------------------------------------------------+
|  YOUR WINDOWS LAPTOP (Docker Desktop: compose.local.yml)          |
|                                                                   |
|  [PostgreSQL 18 + pgvector]  <-->  [Rails Web App :3000]          |
|  [Redis]                     <-->  [Sidekiq Worker]               |
|  [Local Storage ./volumes]         [Optional: Ollama Local AI]    |
+-------------------------------------------------------------------+
         ^                                         ^
         | http://localhost:3000                   | http://<laptop-ip>:3000
         | (Windows App / PWA)                     | (Wi-Fi LAN or Tailscale)
         v                                         v
+------------------------+            +-----------------------------+
|  LAPTOP DESKTOP APP    |            |  YOUR PHONE                 |
|  - start-sure.bat      |            |  Option A: Browser / PWA    |
|  - Edge/Chrome App     |            |  Option B: Flutter App      |
+------------------------+            |    - Local SQLite offline   |
                                      |      queue (works offline!) |
                                      |    - Syncs to laptop API    |
                                      |    - AI Chat uses laptop AI |
                                      +-----------------------------+
```

### What Happens When You Use the Flutter App (`mobile/`)
* **Single Source of Truth:** On first launch, the hardened Flutter app has **no default external server** (`demo.sure.am` is removed) and asks for your laptop URL (e.g., `http://192.168.1.42:3000` or your Tailscale URL).
* **Log Expenses Offline Anywhere:** The Flutter app stores accounts, categories, and new expenses in a local SQLite database (`sqflite`). If your laptop is asleep or you are outside without Tailscale, you can still add transactions on your phone—and `SyncService` automatically pushes them to your laptop's PostgreSQL database once connected.
* **Same Accounts & Balances Everywhere:** Any transaction added on your phone updates your laptop dashboard, budgets, and credit card balances (and vice versa).
* **Local AI on Your Phone:** The Flutter app's AI Chat screen (`ChatConversationScreen`) calls your laptop's `/api/v1/chats` endpoint, which runs against your local Ollama model on your laptop—so your phone gets full AI assistant features with zero cloud AI calls.

---

## 2. First-Time Setup on Windows

### Prerequisites
* **Docker Desktop for Windows** installed and running (bottom-left status shows **Engine running**).

### Quick Start (1-Click Launcher)
1. Double-click **`start-sure.bat`** in `e:\GItHubRepos\Finance-tracker\wepromise-sure\` (or run `.\start-sure.ps1` in PowerShell).
2. On the very first run, it automatically:
   * Creates `.env` from `.env.local.airgapped.example` with a randomly generated 64-byte `SECRET_KEY_BASE`.
   * Builds the local Docker containers from your audited code (`compose.local.yml`).
   * Waits for the database and Rails server (`http://localhost:3000/up`) to become ready.
   * Prints your **Laptop URL** and **Phone LAN URL(s)**.
   * Opens Sure in a standalone **Windows App window** (via Edge or Chrome `--app` mode).

> **Important:** Back up your `.env` file alongside your backups. Never regenerate `SECRET_KEY_BASE` after creating data, as database encryption keys are derived from it if custom `ACTIVE_RECORD_ENCRYPTION_*` keys are not set.

### Manual PowerShell Commands (If Preferred)
```powershell
cd e:\GItHubRepos\Finance-tracker\wepromise-sure
docker compose -f compose.local.yml up -d --build
docker compose -f compose.local.yml ps
```

---

## 3. Using It Like a Native Windows App

* **Option 1 (One-Click Script):** Double-click **`start-sure.bat`** (pin a shortcut to it on your Desktop/Start Menu). It starts the containers if stopped and opens a clean browserless app window.
* **Option 2 (True Installed Windows PWA):**
  1. Open `http://localhost:3000` in **Microsoft Edge** or **Google Chrome**.
  2. In Edge: **`...` -> Apps -> Install this site as an app**. In Chrome: **Address bar Install icon** (or **`⋮` -> Cast, save, and share -> Install page as app**).
  3. Pin **Sure** to your Windows **Taskbar**.
  4. In **Docker Desktop -> Settings -> General**, enable **"Start Docker Desktop when you sign in to your computer"** so the local server is always ready in the background.

---

## 4. Connecting Your Phone

### Step A: Allow Port 3000 on Your Private Wi-Fi (Run Once as Administrator)
```powershell
New-NetFirewallRule -DisplayName "Sure Local Finance (Port 3000)" -Direction Inbound -Protocol TCP -LocalPort 3000 -Action Allow -Profile Private
```

### Step B: Connect via Phone Browser / PWA (Zero Build Needed)
1. Ensure laptop and phone are on the **same Wi-Fi**.
2. Check the **Phone URL** printed by `start-sure.bat` (e.g., `http://192.168.1.42:3000`).
3. Open that URL on your phone's browser and tap **Add to Home Screen** to use it like an app.

### Step C: Access Away From Home (Optional — Tailscale)
1. Install **Tailscale** (free personal mesh VPN) on both your Windows laptop and your phone and sign in to both.
2. On your phone, connect to `http://<laptop-tailscale-ip>:3000` (e.g., `http://100.x.y.z:3000`)—encrypted end-to-end between your devices without opening router ports. *(Both `100.64.0.0/10` and private LAN IPs are permitted by `AirGapPolicy`.)*

### Step D: Building & Installing the Flutter Mobile App (`mobile/`)
If you install **Flutter SDK** (`>= 3.27.0`) and **Android Studio** on Windows:
1. Regenerate clean Flutter dependencies (removes the stripped `sentry_flutter` and `upgrader` plugin bindings):
   ```powershell
   cd e:\GItHubRepos\Finance-tracker\wepromise-sure\mobile
   flutter pub get
   flutter test
   ```
2. Build and install on your Android phone (with USB Debugging enabled):
   ```powershell
   flutter build apk --release
   flutter install
   ```
   *(The Android manifest is pre-configured with `mobile/android/app/src/main/res/xml/network_security_config.xml` so it can reach `http://<your-laptop-ip>:3000` over local Wi-Fi. If you assign your laptop a static LAN IP or use Tailscale HTTPS, you can tighten `network_security_config.xml` to `<domain-config>` for that single host.)*
3. Open **Sure Finances** on your phone and enter `http://<your-laptop-ip>:3000` when prompted.

---

## 5. Multi-Account Day-to-Day Expense Setup

1. **Create Your Accounts (`Accounts -> New Account`):**
   * **Debit / Bank / Cash:** Add each as **Depository** (`Checking`, `Savings`, or `Cash`).
   * **Credit Cards:** Add each as **Credit Card**, and enter its **Credit Limit**, **Statement Close Day**, and **Due Day** to track utilization and bill due dates.
2. **Recording Everyday Purchases:**
   * Log each expense under the specific Debit Card, Credit Card, or Cash account used.
3. **Paying a Credit Card Bill:**
   * Record the payment as a **Transfer** from your **Debit/Checking** account to your **Credit Card** account. This reduces your card debt and checking balance accurately **without double-counting it as a new expense**.

---

## 6. Optional: 100% Local AI (Ollama)

To use AI financial chat, auto-categorization, or PDF statement parsing completely offline on both your laptop and phone:
1. Edit `.env` and uncomment the local AI block:
   ```env
   OPENAI_ACCESS_TOKEN=local-ollama
   OPENAI_URI_BASE=http://ollama:11434/v1
   OPENAI_MODEL=llama3.1:8b
   VECTOR_STORE_PROVIDER=pgvector
   EMBEDDING_URI_BASE=http://ollama:11434/v1
   EMBEDDING_MODEL=mxbai-embed-large
   EMBEDDING_DIMENSIONS=1024
   ```
2. Start with local AI enabled and pull models once:
   ```powershell
   .\start-sure.ps1 -WithLocalAI
   docker compose -f compose.local.yml exec ollama ollama pull llama3.1:8b
   docker compose -f compose.local.yml exec ollama ollama pull mxbai-embed-large
   ```
3. Enable AI Assistant in Sure's **Settings**. Both the laptop web app and the Flutter phone app will now chat with your local Ollama model.

---

## 7. Daily Maintenance & Backups

* **Start:** Double-click `start-sure.bat`
* **Stop (keep all data):** Double-click `stop-sure.bat`
* **Backup database, uploads & `.env` locally (saved to `./backups/`):** Double-click `backup-sure.bat`
* **Rebuild after editing code:** Run `.\start-sure.ps1 -Rebuild`
* **Verify air-gap at runtime:** Check `docker compose -f compose.local.yml logs web worker` — any unintended external HTTP attempt is immediately blocked and raises `AirGapPolicy::BlockedError`.
