#!/usr/bin/env node
/**
 * Official Antigravity Lifecycle Hook -> Vesper Companion Inbox Bridge
 *
 * Registered in `~/.gemini/config/hooks.json` on `PreInvocation` and `Stop`.
 * - Strictly fail-open (<20ms, zero external dependencies, always emits `{}` on stdout).
 * - Writes atomic JSON event files into `~/Library/Application Support/Vesper/inbox/`
 *   so Vesper's kernel `DispatchSource` watcher reacts with 0% background polling.
 */

import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const INBOX_DIR = path.join(
  os.homedir(),
  'Library',
  'Application Support',
  'Vesper',
  'inbox'
);
const TURN_STARTS_FILE = path.join(INBOX_DIR, '.turn_starts.json');
const MAX_STALE_MS = 5 * 60 * 1000;
const MAX_TURN_AGE_MS = 6 * 60 * 60 * 1000;

function safeReadStdin() {
  try {
    const raw = fs.readFileSync(0, 'utf8').trim();
    if (!raw) return null;
    const parsed = JSON.parse(raw);
    return parsed && typeof parsed === 'object' ? parsed : null;
  } catch {
    return null;
  }
}

function detectSurface(transcriptPath) {
  const p = String(transcriptPath || '').toLowerCase();
  if (p.includes('antigravity-cli')) return 'cli';
  if (p.includes('antigravity-ide')) return 'ide';
  return 'desktop';
}

function cleanUserInput(raw) {
  if (!raw || typeof raw !== 'string') return null;
  let text = raw
    .replace(/<[^>]+>/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  if (!text) return null;
  if (text.length > 48) {
    text = text.slice(0, 47) + '…';
  }
  return text;
}

function readTurnStarts() {
  try {
    const data = JSON.parse(fs.readFileSync(TURN_STARTS_FILE, 'utf8'));
    if (data && typeof data === 'object' && !Array.isArray(data)) {
      const now = Date.now();
      const pruned = {};
      for (const [k, v] of Object.entries(data)) {
        if (typeof v === 'number' && now - v < MAX_TURN_AGE_MS) {
          pruned[k] = v;
        }
      }
      return pruned;
    }
  } catch {}
  return {};
}

function writeTurnStarts(map) {
  try {
    fs.mkdirSync(INBOX_DIR, { recursive: true });
    const tmp = `${TURN_STARTS_FILE}.${process.pid}.tmp`;
    fs.writeFileSync(tmp, JSON.stringify(map), 'utf8');
    fs.renameSync(tmp, TURN_STARTS_FILE);
  } catch {}
}

function pruneStaleInboxFiles() {
  try {
    const now = Date.now();
    for (const name of fs.readdirSync(INBOX_DIR)) {
      if (!name.endsWith('.json') || name.startsWith('.')) continue;
      const full = path.join(INBOX_DIR, name);
      try {
        const st = fs.statSync(full);
        if (now - st.mtimeMs > MAX_STALE_MS) {
          fs.unlinkSync(full);
        }
      } catch {}
    }
  } catch {}
}

function emitAtomicEvent(event) {
  try {
    fs.mkdirSync(INBOX_DIR, { recursive: true });
    pruneStaleInboxFiles();
    const id = event.id || crypto.randomUUID();
    const finalName = `evt_${Date.now()}_${id.slice(0, 8)}.json`;
    const tmpPath = path.join(INBOX_DIR, `.tmp_${process.pid}_${id.slice(0, 8)}`);
    const finalPath = path.join(INBOX_DIR, finalName);
    fs.writeFileSync(tmpPath, JSON.stringify({ ...event, id }), 'utf8');
    fs.renameSync(tmpPath, finalPath);
  } catch {}
}

function main() {
  if (process.env.VESPER_EMBEDDED_CALLER === '1') return;

  const payload = safeReadStdin();
  if (!payload) return;

  const hookEvent = String(payload.hookEventName || '');
  const convId = String(payload.conversationId || process.env.ANTIGRAVITY_CONVERSATION_ID || '').trim();
  const surface = detectSurface(payload.transcriptPath);
  const bundleIdentifier = surface === 'cli' ? null : 'com.google.antigravity';
  const taskTitle = cleanUserInput(payload.lastUserInput);

  if (hookEvent === 'PreInvocation') {
    // Only act once per turn on invocationNum === 0 so multi-tool loops stay zero-overhead.
    if (Number(payload.invocationNum || 0) !== 0) return;

    if (convId) {
      const starts = readTurnStarts();
      starts[convId] = Date.now();
      writeTurnStarts(starts);
    }

    if (surface !== 'cli') {
      emitAtomicEvent({
        source: 'antigravity',
        surface,
        kind: 'turn_started',
        conversationId: convId || null,
        taskTitle,
        summary: null,
        durationSeconds: null,
        bundleIdentifier,
        timestamp: new Date().toISOString(),
      });
    }
    return;
  }

  if (hookEvent === 'Stop') {
    const reason = String(payload.terminationReason || '');
    if (reason === 'USER_CANCELED' || Boolean(payload.continuationActive)) {
      return;
    }

    const isFailure =
      reason === 'ERROR' ||
      reason === 'MAX_INVOCATIONS' ||
      reason === 'MAX_FORCED_INVOCATIONS' ||
      reason === 'MAX_TOKEN_BUDGET_EXCEEDED';

    if (!isFailure) {
      if (reason && reason !== 'NO_TOOL_CALL' && reason !== 'INJECTED_RESPONSE') {
        return;
      }
      if (payload.fullyIdle === false) {
        return;
      }
    }

    let durationSeconds = null;
    if (convId) {
      const starts = readTurnStarts();
      if (typeof starts[convId] === 'number') {
        durationSeconds = Math.max(0, (Date.now() - starts[convId]) / 1000);
        delete starts[convId];
        writeTurnStarts(starts);
      }
    }

    emitAtomicEvent({
      source: 'antigravity',
      surface,
      kind: isFailure ? 'turn_failed' : 'turn_completed',
      conversationId: convId || null,
      taskTitle,
      summary: payload.error ? String(payload.error).slice(0, 140) : null,
      durationSeconds,
      bundleIdentifier,
      timestamp: new Date().toISOString(),
    });
  }
}

try {
  main();
} catch {
  // Strictly fail-open: never disrupt Antigravity execution.
} finally {
  process.stdout.write('{}\n');
}
