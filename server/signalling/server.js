"use strict";

const http = require("node:http");
const crypto = require("node:crypto");
const { WebSocketServer, WebSocket } = require("ws");

const PORT = Number.parseInt(process.env.PORT || "8443", 10);
const HOST = process.env.HOST || "0.0.0.0";
const HMAC_CLOCK_SKEW_SEC = Number.parseInt(
  process.env.HMAC_CLOCK_SKEW_SEC || "300",
  10
);
const SIGNALLING_SECRET = process.env.SIGNALLING_SECRET || "";
const TURN_SECRET = process.env.TURN_SECRET || "";
const TURN_URLS = (process.env.TURN_URLS || "")
  .split(",")
  .map((u) => u.trim())
  .filter(Boolean);
const TURN_TTL_SEC = Number.parseInt(process.env.TURN_TTL_SEC || "3600", 10);
const AUTH_TIMEOUT_MS = Number.parseInt(
  process.env.AUTH_TIMEOUT_MS || "10000",
  10
);
const HEARTBEAT_INTERVAL_MS = Number.parseInt(
  process.env.HEARTBEAT_INTERVAL_MS || "30000",
  10
);
const MAX_PAYLOAD_BYTES = Number.parseInt(
  process.env.MAX_PAYLOAD_BYTES || "65536",
  10
);

const VALID_ROLES = new Set(["mac", "android"]);
const RELAY_TYPES = new Set(["offer", "answer", "ice-candidate", "hangup"]);

if (!SIGNALLING_SECRET) {
  console.error(
    "[fatal] SIGNALLING_SECRET environment variable must be set for HMAC-SHA256 authentication."
  );
  process.exit(1);
}

/**
 * Active authenticated clients keyed by deviceId.
 * @type {Map<string, { ws: WebSocket, deviceId: string, role: "mac"|"android", pairId: string, connectedAt: number }>}
 */
const clientsById = new Map();

/**
 * Active clients grouped by pairId -> Set<deviceId>.
 * @type {Map<string, Set<string>>}
 */
const pairsById = new Map();

/**
 * Short-lived replay cache keyed by `${deviceId}:${signature}` -> expiresAtMs.
 * @type {Map<string, number>}
 */
const seenSignatures = new Map();

function pruneReplayCache(nowMs) {
  for (const [key, expiresAt] of seenSignatures.entries()) {
    if (expiresAt <= nowMs) {
      seenSignatures.delete(key);
    }
  }
}

/**
 * Verifies HMAC-SHA256 signature over `${deviceId}:${role}:${pairId}:${timestamp}`.
 */
function verifyRegistrationHmac({ deviceId, role, pairId, timestamp, signature }) {
  if (
    typeof deviceId !== "string" ||
    !deviceId ||
    deviceId.length > 128 ||
    !VALID_ROLES.has(role) ||
    typeof pairId !== "string" ||
    !pairId ||
    pairId.length > 128 ||
    typeof signature !== "string" ||
    !/^[0-9a-fA-F]{64}$/.test(signature)
  ) {
    return { ok: false, reason: "Malformed registration fields" };
  }

  const ts = Number(timestamp);
  if (!Number.isFinite(ts)) {
    return { ok: false, reason: "Invalid timestamp" };
  }

  const nowSec = Math.floor(Date.now() / 1000);
  if (Math.abs(nowSec - ts) > HMAC_CLOCK_SKEW_SEC) {
    return { ok: false, reason: "Timestamp outside allowed clock skew" };
  }

  const replayKey = `${deviceId}:${signature.toLowerCase()}`;
  const nowMs = Date.now();
  pruneReplayCache(nowMs);
  if (seenSignatures.has(replayKey)) {
    return { ok: false, reason: "Replayed registration signature" };
  }

  const payload = `${deviceId}:${role}:${pairId}:${ts}`;
  const expected = crypto
    .createHmac("sha256", SIGNALLING_SECRET)
    .update(payload)
    .digest();
  const provided = Buffer.from(signature, "hex");

  if (
    expected.length !== provided.length ||
    !crypto.timingSafeEqual(expected, provided)
  ) {
    return { ok: false, reason: "Invalid HMAC signature" };
  }

  seenSignatures.set(replayKey, nowMs + HMAC_CLOCK_SKEW_SEC * 1000);
  return { ok: true };
}

/**
 * Generates time-limited coturn `use-auth-secret` ICE server credentials.
 */
function buildIceServers(deviceId) {
  if (!TURN_URLS.length) {
    return undefined;
  }

  const entry = { urls: TURN_URLS };
  if (TURN_SECRET) {
    const expiry = Math.floor(Date.now() / 1000) + TURN_TTL_SEC;
    const username = `${expiry}:${deviceId}`;
    const credential = crypto
      .createHmac("sha1", TURN_SECRET)
      .update(username)
      .digest("base64");
    entry.username = username;
    entry.credential = credential;
  }
  return [entry];
}

function sendJson(ws, payload) {
  if (ws.readyState === WebSocket.OPEN) {
    ws.send(JSON.stringify(payload));
  }
}

function getPairPeers(pairId, excludeDeviceId) {
  const memberIds = pairsById.get(pairId);
  if (!memberIds) return [];
  const peers = [];
  for (const id of memberIds) {
    if (id === excludeDeviceId) continue;
    const peer = clientsById.get(id);
    if (peer) {
      peers.push({
        deviceId: peer.deviceId,
        role: peer.role,
        online: peer.ws.readyState === WebSocket.OPEN,
      });
    }
  }
  return peers;
}

function notifyPairPresence(pairId, subjectClient, online) {
  const memberIds = pairsById.get(pairId);
  if (!memberIds) return;
  for (const id of memberIds) {
    if (id === subjectClient.deviceId) continue;
    const peer = clientsById.get(id);
    if (peer) {
      sendJson(peer.ws, {
        type: "peer-status",
        pairId,
        deviceId: subjectClient.deviceId,
        role: subjectClient.role,
        online,
      });
    }
  }
}

function removeClient(client) {
  const current = clientsById.get(client.deviceId);
  if (current !== client) {
    return;
  }
  clientsById.delete(client.deviceId);

  const memberIds = pairsById.get(client.pairId);
  if (memberIds) {
    memberIds.delete(client.deviceId);
    if (memberIds.size === 0) {
      pairsById.delete(client.pairId);
    }
  }

  notifyPairPresence(client.pairId, client, false);
}

const server = http.createServer((req, res) => {
  if (req.method === "GET" && req.url === "/health") {
    let macCount = 0;
    let androidCount = 0;
    for (const client of clientsById.values()) {
      if (client.role === "mac") macCount += 1;
      else if (client.role === "android") androidCount += 1;
    }

    const body = JSON.stringify({
      status: "ok",
      uptimeSec: Math.floor(process.uptime()),
      clients: {
        total: clientsById.size,
        mac: macCount,
        android: androidCount,
      },
      pairs: pairsById.size,
    });
    res.writeHead(200, {
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
    });
    res.end(body);
    return;
  }

  res.writeHead(404, { "Content-Type": "application/json" });
  res.end(JSON.stringify({ error: "Not found" }));
});

const wss = new WebSocketServer({
  server,
  maxPayload: MAX_PAYLOAD_BYTES,
});

wss.on("connection", (ws) => {
  let authedClient = null;
  ws.isAlive = true;

  const authTimer = setTimeout(() => {
    if (!authedClient) {
      sendJson(ws, {
        type: "error",
        code: "AUTH_TIMEOUT",
        message: "Registration required before timeout",
      });
      ws.close(4008, "Registration timeout");
    }
  }, AUTH_TIMEOUT_MS);

  ws.on("pong", () => {
    ws.isAlive = true;
  });

  ws.on("message", (raw) => {
    let msg;
    try {
      msg = JSON.parse(raw.toString("utf8"));
    } catch {
      sendJson(ws, {
        type: "error",
        code: "INVALID_JSON",
        message: "Message must be valid JSON",
      });
      return;
    }

    if (!msg || typeof msg !== "object" || typeof msg.type !== "string") {
      sendJson(ws, {
        type: "error",
        code: "INVALID_MESSAGE",
        message: "Missing message type",
      });
      return;
    }

    if (!authedClient) {
      if (msg.type !== "register") {
        sendJson(ws, {
          type: "error",
          code: "UNAUTHENTICATED",
          message: "First message must be register",
        });
        ws.close(4001, "Unauthenticated");
        return;
      }

      const check = verifyRegistrationHmac(msg);
      if (!check.ok) {
        sendJson(ws, {
          type: "error",
          code: "AUTH_FAILED",
          message: check.reason,
        });
        ws.close(4003, check.reason);
        return;
      }

      clearTimeout(authTimer);

      const existing = clientsById.get(msg.deviceId);
      if (existing) {
        removeClient(existing);
        existing.ws.close(4009, "Replaced by new connection");
      }

      authedClient = {
        ws,
        deviceId: msg.deviceId,
        role: msg.role,
        pairId: msg.pairId,
        connectedAt: Date.now(),
      };
      clientsById.set(authedClient.deviceId, authedClient);

      let memberIds = pairsById.get(authedClient.pairId);
      if (!memberIds) {
        memberIds = new Set();
        pairsById.set(authedClient.pairId, memberIds);
      }
      memberIds.add(authedClient.deviceId);

      const iceServers = buildIceServers(authedClient.deviceId);
      const registeredPayload = {
        type: "registered",
        deviceId: authedClient.deviceId,
        role: authedClient.role,
        pairId: authedClient.pairId,
        peers: getPairPeers(authedClient.pairId, authedClient.deviceId),
      };
      if (iceServers) {
        registeredPayload.iceServers = iceServers;
      }

      sendJson(ws, registeredPayload);
      notifyPairPresence(authedClient.pairId, authedClient, true);
      return;
    }

    if (msg.type === "presence") {
      const requestedPairId =
        typeof msg.pairId === "string" && msg.pairId
          ? msg.pairId
          : authedClient.pairId;
      if (requestedPairId !== authedClient.pairId) {
        sendJson(ws, {
          type: "error",
          code: "FORBIDDEN",
          message: "Cannot query presence outside your pairId",
        });
        return;
      }
      sendJson(ws, {
        type: "presence",
        pairId: authedClient.pairId,
        peers: getPairPeers(authedClient.pairId, authedClient.deviceId),
      });
      return;
    }

    if (RELAY_TYPES.has(msg.type)) {
      let target = null;
      if (typeof msg.to === "string" && msg.to) {
        const candidate = clientsById.get(msg.to);
        if (candidate && candidate.pairId === authedClient.pairId) {
          target = candidate;
        }
      } else {
        const memberIds = pairsById.get(authedClient.pairId);
        if (memberIds) {
          for (const id of memberIds) {
            if (id === authedClient.deviceId) continue;
            const peer = clientsById.get(id);
            if (peer && peer.role !== authedClient.role) {
              target = peer;
              break;
            }
          }
        }
      }

      if (!target || target.ws.readyState !== WebSocket.OPEN) {
        sendJson(ws, {
          type: "error",
          code: "PEER_OFFLINE",
          message: "Target peer is not connected",
          to: msg.to || null,
        });
        return;
      }

      const forwarded = {
        ...msg,
        from: authedClient.deviceId,
        fromRole: authedClient.role,
        pairId: authedClient.pairId,
        to: target.deviceId,
      };
      sendJson(target.ws, forwarded);
      return;
    }

    sendJson(ws, {
      type: "error",
      code: "UNSUPPORTED_TYPE",
      message: `Unsupported message type: ${msg.type}`,
    });
  });

  ws.on("close", () => {
    clearTimeout(authTimer);
    if (authedClient) {
      removeClient(authedClient);
      authedClient = null;
    }
  });

  ws.on("error", () => {
    clearTimeout(authTimer);
    if (authedClient) {
      removeClient(authedClient);
      authedClient = null;
    }
  });
});

const heartbeat = setInterval(() => {
  for (const ws of wss.clients) {
    if (ws.isAlive === false) {
      ws.terminate();
      continue;
    }
    ws.isAlive = false;
    ws.ping();
  }
}, HEARTBEAT_INTERVAL_MS);

wss.on("close", () => {
  clearInterval(heartbeat);
});

function shutdown(signal) {
  console.log(`[signalling] Received ${signal}, shutting down...`);
  clearInterval(heartbeat);
  for (const ws of wss.clients) {
    ws.close(1001, "Server shutting down");
  }
  server.close(() => {
    process.exit(0);
  });
  setTimeout(() => process.exit(0), 5000).unref();
}

process.on("SIGTERM", () => shutdown("SIGTERM"));
process.on("SIGINT", () => shutdown("SIGINT"));

server.listen(PORT, HOST, () => {
  console.log(
    `[signalling] TailDroid Anywhere listening on ${HOST}:${PORT} (skew=${HMAC_CLOCK_SKEW_SEC}s)`
  );
});
