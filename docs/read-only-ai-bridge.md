# Read-Only Local AI Bridge Guide (`:4000/v1` / MCP)

Goal: let your local AI (`private` / PocketPal AI / `llama.cpp` / LiteLLM on `:4000/v1`) answer **read-only** personal spending questions from Sure **without write access and without exposing your login password or database credentials**.

---

## 1. Recommended Pattern: Dedicated Read-Only MCP / Token

1. **Create a dedicated read-only API token** inside Sure (`Settings → API Keys` or `MCP`):
   * Scope: **`read` only** — never grant `read_write` to an external AI agent.
   * Name it clearly (e.g., `local-ai-readonly`).
   * Mobile OAuth tokens are already blocked from `/mcp` (`MobileDevice.mobile_token?`).
2. **Keep Sure bound locally:**
   * `compose.local.yml` defaults to `BIND_IP=127.0.0.1`.
   * Your local AI bridge / MCP wrapper talks only to `http://127.0.0.1:3000`.
3. **Always strip PII before sending answers to any LLM:**
   * Pass Sure's response text through the same redaction rules as `Ai::PrivacyMasker` (account numbers, card last-4, UPI VPAs, PAN/Aadhaar, phone, email).

---

## 2. Safe Read-Only Endpoints to Expose (Whitelist)

Allow **GET only** (or read-only MCP tools) in your local bridge:

| Purpose | Read-Only Endpoint / Source | Notes |
| :--- | :--- | :--- |
| Accounts & balances | `GET /api/v1/accounts` | Strip account number/mask before passing to LLM |
| Recent transactions | `GET /api/v1/transactions?start_date=&end_date=` | Compact JSON (`date`, `name`, `amount`, `category`) for 4B–8B models |
| Cash flow summary | `GET /api/v1/cash_flow` | Supports Indian FY (`Apr–Mar`) date ranges |
| Budgets | `GET /api/v1/budgets` | Monthly/category caps vs actual |
| Health check | `GET /up` | Zero data exposed |

**Explicitly block in your bridge:** `POST`, `PATCH`, `PUT`, `DELETE`, `/api/v1/auth/*`, `/settings/*`, and any raw database access (`POSTGRES_*` stays strictly inside Docker's `sure_local` network).

---

## 3. Minimal Local Architecture (No Credentials in Prompts)

```text
Phone (iQOO 12 PocketPal :8080) or LiteLLM (:4000/v1)
        │  (Tailscale / 127.0.0.1 only)
        ▼
Thin Local Read-Only Bridge (holds SURE_READONLY_TOKEN in env)
        │  GET only + strips PII / last-4 / VPA
        ▼
Sure Rails (127.0.0.1:3000, AirGapPolicy enforced)
```

* Keep `temperature: 0.2–0.3` and return compact JSON summaries (aggregates rather than thousands of raw rows) so small local 4B–8B models answer accurately and fast.
* If you later connect `deepseek-harness` (`127.0.0.1:3080`), register only read-only tools pointing at the same bridge.
