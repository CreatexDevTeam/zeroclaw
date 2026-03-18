# ZeroClaw WebSocket Reference (Mobile Developer)

This document describes the **gateway WebSocket chat** endpoint implemented in `src/gateway/ws.rs`.

Last verified: **March 18, 2026**.

## Overview

- **Endpoint**: `GET /ws/chat`
- **Purpose**: Send a chat message to ZeroClaw and receive the assistant response.
- **Transport**: WebSocket (text frames with JSON payloads)
- **State**: Each WebSocket connection hosts a **persistent agent instance**, so conversation history is retained for the lifetime of the socket.
- **Optional memory session**: Provide `session_id` so memory uses a stable session identity.

## Quick start

1. Pair (only if pairing is enabled on the gateway):
   - `POST /pair` with header `X-Pairing-Code: <one-time-code>`
   - Save the returned bearer token.
2. Connect WebSocket:
   - `ws://<host>:<port>/ws/chat` (or `wss://...` behind TLS)
3. Send a message:
   - `{"type":"message","content":"Hello"}`
4. Receive a response:
   - `{"type":"done","full_response":"..."}`

## Authentication (pairing token)

Whether auth is required is controlled by gateway config: `[gateway] require_pairing` (default is typically `true`).

### Pairing flow

Exchange a one-time pairing code for a bearer token:

- **HTTP**: `POST /pair`
- **Header**: `X-Pairing-Code: <pairing-code>`
- **Success response** (`200`):

```json
{
  "paired": true,
  "persisted": true,
  "token": "zc_...token...",
  "message": "Save this token — use it as Authorization: Bearer <token>"
}
```

### Supplying the token to the WebSocket

Token extraction precedence (first non-empty wins):

1. `Authorization: Bearer <token>` HTTP header (best for mobile)
2. `Sec-WebSocket-Protocol` entry of the form `bearer.<token>`
3. `?token=<token>` query parameter

Notes:

- Some clients (especially browser `WebSocket`) cannot set custom headers; the **subprotocol** and **query parameter** methods exist for those environments.
- If pairing is enabled and no valid token is provided, the upgrade is rejected with **HTTP 401**.

## Subprotocol (`Sec-WebSocket-Protocol`)

The gateway supports an application subprotocol string:

- `zeroclaw.v1`

If the client includes `zeroclaw.v1` in `Sec-WebSocket-Protocol`, the server will echo/agree to it during the handshake.

You may also include the bearer token in the same header as an additional “subprotocol token”:

- `Sec-WebSocket-Protocol: zeroclaw.v1, bearer.<token>`

This is primarily for browser/WebSocket stacks that support subprotocols but not headers.

## Query parameters

`GET /ws/chat` accepts:

- `token` (string, optional): bearer token (fallback auth mechanism)
- `session_id` (string, optional): memory/session identity for this WebSocket

Example:

- `/ws/chat?session_id=mobile_user_123&token=zc_...`

## Message format (JSON)

All application messages are **UTF-8 JSON** sent as WebSocket **text** frames.

### Client → server

#### Chat message

```json
{
  "type": "message",
  "content": "Hello"
}
```

Rules:

- Only messages with `"type":"message"` are processed.
- Empty `content` is ignored.
- Non-JSON frames or invalid JSON yields an error response (see below).

### Server → client

#### Done (final response)

```json
{
  "type": "done",
  "full_response": "…assistant output…"
}
```

#### Error

```json
{
  "type": "error",
  "message": "…sanitized error text…"
}
```

Common error cases:

- Invalid JSON: `"message": "Invalid JSON"`
- Agent initialization failure: `"Failed to initialise agent: ..."`
- Provider/model failures (network, auth, rate-limit, etc.) return a sanitized error string.

### Streaming / tool-call events

You may see older references to events like `"chunk"`, `"tool_call"`, or `"tool_result"`. The current `ws/chat` implementation **does not stream** partial tokens and **does not emit tool-call events** over this socket; it sends only `done` or `error` per inbound user message.

If you need lifecycle/telemetry events, the gateway exposes **SSE** at `GET /api/events` (separate from WebSocket).

## Conversation and sessions

### Per-socket history

The agent is constructed once per connection and then reused for each incoming `"message"` on that socket. This means:

- Keep the socket open to maintain conversational context.
- If you disconnect and reconnect, you should expect the model context to reset (unless you use memory features that persist outside the socket).

### `session_id` and memory

If you pass `session_id`, the agent uses it as its memory session identifier. Recommended patterns:

- Stable per-user: `session_id = "user_<id>"`
- Stable per chat/thread: `session_id = "user_<id>_thread_<threadId>"`

Constraints:

- Keep it reasonably short (it may be stored/used as an identifier in memory backends).
- Treat it as a **non-secret identifier** (don’t put tokens or PII inside it).

## Reconnection strategy (mobile)

Recommended:

- Exponential backoff reconnect on network loss (e.g. 0.5s → 1s → 2s → 5s → 10s, capped).
- Use ping/pong or a periodic application heartbeat if your WebSocket library doesn’t auto-keepalive.
- On reconnect, re-send any **user-visible “pending” message** only if you have idempotency at the app layer (the gateway does not provide message IDs for dedupe on `/ws/chat`).

## iOS example (URLSessionWebSocketTask)

Using **Authorization header** (recommended on mobile):

```swift
import Foundation

let token = "<YOUR_PAIRING_TOKEN>"
let url = URL(string: "ws://127.0.0.1:42617/ws/chat?session_id=mobile_user_123")!

var request = URLRequest(url: url)
request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

let task = URLSession.shared.webSocketTask(with: request)
task.resume()

let msg = #"{"type":"message","content":"Hello from iOS"}"#
task.send(.string(msg)) { error in
    if let error = error { print("send error:", error) }
}

func receiveLoop() {
    task.receive { result in
        switch result {
        case .failure(let error):
            print("receive error:", error)
        case .success(let message):
            switch message {
            case .string(let text):
                print("ws text:", text)
            case .data(let data):
                print("ws data:", data)
            @unknown default:
                break
            }
            receiveLoop()
        }
    }
}

receiveLoop()
```

## Android example (OkHttp)

Using **Authorization header**:

```kotlin
import okhttp3.*

val token = "<YOUR_PAIRING_TOKEN>"
val url = "ws://10.0.2.2:42617/ws/chat?session_id=mobile_user_123" // emulator -> host

val request = Request.Builder()
  .url(url)
  .addHeader("Authorization", "Bearer $token")
  .build()

val client = OkHttpClient()

val ws = client.newWebSocket(request, object : WebSocketListener() {
  override fun onOpen(webSocket: WebSocket, response: Response) {
    webSocket.send("""{"type":"message","content":"Hello from Android"}""")
  }

  override fun onMessage(webSocket: WebSocket, text: String) {
    // Expect: {"type":"done","full_response":"..."} or {"type":"error","message":"..."}
    println("ws message: $text")
  }

  override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
    println("ws failure: $t")
  }
})
```

## Debugging

### Basic connectivity

- Check gateway health: `GET /health`
- Check whether pairing is required: `GET /health` returns `require_pairing`
- Pair (if required): `POST /pair` with `X-Pairing-Code`

### WebSocket handshake errors

- **401 Unauthorized**: pairing required and token missing/invalid
- **Client connects but no responses**:
  - Ensure you are sending JSON text frames with `"type":"message"`
  - Ensure `content` is non-empty

## Security notes (mobile)

- Prefer `wss://` when the gateway is exposed off-device or over untrusted networks.
- Treat pairing tokens as secrets; store in Keychain/Keystore.
- Avoid `?token=...` in production mobile apps (tokens can leak via logs/proxies); use headers instead.

