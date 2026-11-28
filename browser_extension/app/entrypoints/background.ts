import { browser } from 'wxt/browser';
import { defineBackground } from 'wxt/utils/define-background';
import {
  getOnSendHeadersExtraInfoSpec,
  isFirefoxBrowser,
  supportsDownloadDeterminingFilename,
} from '@/lib/browser';
import {
  DEFAULT_DESKTOP_SERVICE_PORT,
  EXTENSION_NOTIFICATION_TITLE,
  getAutoDiscoveryCandidatePorts,
  getHanabiDesktopServiceUrl,
  normalizeDesktopServicePort,
} from '@/lib/extension-meta';
import {
  DEFAULT_BROWSER_SMALL_FILE_THRESHOLD,
  STORAGE_DEFAULTS,
  STORAGE_KEYS,
  normalizeBrowserDownloadHandlingMode,
  normalizePortMode,
  type BrowserDownloadHandlingMode,
  type PortMode,
} from '@/lib/storage';

const HEARTBEAT_ALARM = 'hanabi-connection-heartbeat';
const DESKTOP_REQUEST_TIMEOUT = 3000;
const DESKTOP_HEALTH_REQUEST_TIMEOUT = 650;
const CONNECTED_CHECK_CACHE_TTL = 30 * 1000;
const DISCONNECTED_CHECK_CACHE_TTL = 30 * 1000;
const AUTO_HANDOFF_CONNECTED_RECHECK_TTL = 2 * 1000;
const HEARTBEAT_MIN_INTERVAL = 3 * 60 * 1000;
const HEARTBEAT_ALARM_INTERVAL_MINUTES = 3;
const NEARBY_SCAN_PORT_RANGE = 3;
const PORT_SCAN_CONCURRENCY = 4;
const MAX_CONCURRENT_DESKTOP_HANDOFFS = 4;
const TELEMETRY_PUSH_COALESCE_MS = 1000;
const HEADER_SNAPSHOT_TTL = 45 * 1000;
const HEADER_SNAPSHOT_LIMIT = 80;
const MAX_HEADER_VALUE_LENGTH = 8192;
const MAX_HEADER_TOTAL_CHARS = 24 * 1024;
const NOTIFICATION_DEDUP_TTL = 4000;
const AUTO_HANDOFF_DEDUP_TTL = 4000;
const AUTO_HANDOFF_ID_DEDUP_TTL = 6000;
const MAX_RECENT_DEDUP_ENTRIES = 1000;
const PRUNE_INTERVAL = 10 * 1000;
const MAX_LOG_ENTRIES = 100;
const MAX_LOGS_PER_PUSH = 40;
const SESSION_WAKE_COUNT_KEY = 'hanabi_sw_wake_count';

const CAPTURED_HEADER_NAMES = new Set([
  'accept',
  'accept-language',
  'authorization',
  'cookie',
  'referer',
  'user-agent',
]);

// Exclude 'other' (favicons, prefetches, pings, CSP reports, SW fetches) to avoid
// unnecessary network-service IPC traffic from background tabs.
const HEADER_CAPTURE_FILTER = {
  urls: ['http://*/*', 'https://*/*'],
  types: ['main_frame', 'sub_frame', 'object'],
} satisfies Parameters<
  typeof browser.webRequest.onSendHeaders.addListener
>[1];

type PortScanMode = 'primary' | 'nearby' | 'full';
const PORT_SCAN_RANK: Record<PortScanMode, number> = {
  primary: 0,
  nearby: 1,
  full: 2,
};
type LogLevel = 'info' | 'warn' | 'error';
type LogCategory = 'sw' | 'network' | 'webRequest' | 'download' | 'alarm';

export type ExtensionLogEntry = {
  id: number;
  ts: number;
  level: LogLevel;
  category: LogCategory;
  message: string;
  durationMs?: number;
};

export type ExtensionTelemetrySnapshot = {
  swStartedAt: number;
  swUptimeMs: number;
  swWakeCount: number;
  lastHydrateDurationMs: number;
  webRequestAttached: boolean;
  webRequestEventsTotal: number;
  webRequestLoopbackSkipped: number;
  webRequestFilteredOut: number;
  headerCacheSize: number;
  headerCacheLimit: number;
  headerCacheEstimatedBytes: number;
  healthChecksTotal: number;
  healthChecksFailed: number;
  lastHealthLatencyMs: number;
  avgHealthLatencyMs: number;
  lastPortScanMode: PortScanMode;
  lastPortScanDurationMs: number;
  totalPortsProbed: number;
  handoffsSucceeded: number;
  handoffsFailed: number;
  handoffsSkippedSmallFile: number;
  contextMenuDownloads: number;
};

const MENU_IDS = {
  link: 'hanabi-send-link',
  image: 'hanabi-send-image',
  audio: 'hanabi-send-audio',
  video: 'hanabi-send-video',
  page: 'hanabi-send-page',
} as const;

let initializePromise: Promise<void> | null = null;
let hydratePromise: Promise<void> | null = null;
let contextMenuSyncPromise: Promise<void> = Promise.resolve();
let connectionCheckPromise: Promise<boolean> | null = null;
let connectionCheckScanMode: PortScanMode = 'primary';
let lastConnectionCheck:
  | {
      checkedAt: number;
      connected: boolean;
    }
  | null = null;
let lastHeartbeatAt = 0;
let lastPersistedConnectionStatus: boolean | null = null;
let lastPersistedPopupLocale: string | null = null;
let lastAppliedBadgeKey: string | null = null;
let lastDesktopHandoffPolicy: DesktopHandoffPolicy = {
  mode: 'smart',
  smallFileThreshold: DEFAULT_BROWSER_SMALL_FILE_THRESHOLD,
};
let headerCaptureEnabled = false;
let lastPruneTime = 0;

let cachedSettings: ExtensionSettings | null = null;
let settingsLoadPromise: Promise<ExtensionSettings> | null = null;
let settingsVersion = 0;

let telemetryPushTimer: ReturnType<typeof setTimeout> | null = null;
let telemetryPushInFlight: Promise<boolean> | null = null;
let telemetryPushPending = false;
let telemetryPushPendingIncludeAll = false;

let activeDesktopHandoffs = 0;
let pendingDesktopHandoffHead = 0;
const pendingDesktopHandoffResolvers: Array<() => void> = [];

// Bounded runtime telemetry & ring-buffer logs
const swStartedAt = Date.now();
let swWakeCount = 1;
let lastHydrateDurationMs = 0;
let webRequestEventsTotal = 0;
let webRequestLoopbackSkipped = 0;
let webRequestFilteredOut = 0;
let healthChecksTotal = 0;
let healthChecksFailed = 0;
let lastHealthLatencyMs = 0;
let healthLatencySumMs = 0;
let healthLatencySamples = 0;
let lastPortScanMode: PortScanMode = 'primary';
let lastPortScanDurationMs = 0;
let totalPortsProbed = 0;
let handoffsSucceeded = 0;
let handoffsFailed = 0;
let handoffsSkippedSmallFile = 0;
let contextMenuDownloads = 0;

let nextLogId = 1;
let lastPushedLogId = 0;
const recentLogs: ExtensionLogEntry[] = [];

type HeaderRecord = Record<string, string>;
type HeaderSnapshot = {
  headers: HeaderRecord;
  capturedAt: number;
  supportsRange: boolean;
  estimatedBytes: number;
};

type DesktopBridgeResponse = {
  api_port?: number;
  connected_port?: number;
  requires_port_switch?: boolean;
  service_host?: string;
};

type DesktopHealthResponse = DesktopBridgeResponse & {
  status?: string;
  locale?: string;
  browser_download_handling_mode?: string;
  browser_download_small_file_threshold?: number;
};

type HeartbeatResponse = DesktopBridgeResponse & {
  success?: boolean;
};

type DownloadPayload = {
  url: string;
  filename: string;
  referer: string;
  user_agent: string;
  cookies: string;
  headers: HeaderRecord;
  file_size?: number;
  total_bytes?: number;
  mime?: string;
  danger?: string;
  from_browser: boolean;
  browser: string;
};

type ConnectionCheckOptions = {
  force?: boolean;
  sendHeartbeat?: boolean;
  portScan?: PortScanMode;
  maxAgeMs?: number;
};

type FetchDesktopOptions = {
  preferredPort?: number;
  portScan?: PortScanMode;
  timeoutMs?: number;
};

type DesktopHandoffPolicy = {
  mode: BrowserDownloadHandlingMode;
  smallFileThreshold: number;
};

type ExtensionSettings = {
  isConnected: boolean;
  popupLocale: string;
  shouldDisableExtension: boolean;
  enableAutomaticHandoff: boolean;
  enableContextMenus: boolean;
  showNotifications: boolean;
  showConnectionBadge: boolean;
  desktopServicePort: number;
  portMode: PortMode;
};

const browserKind = isFirefoxBrowser() ? 'firefox' : 'chromium';
const browserDisplayName = isFirefoxBrowser() ? 'Firefox' : 'Chromium';
const sessionId = `${browserKind}-${browser.runtime.id}-${Date.now()}-${Math.random()
  .toString(36)
  .slice(2)}`;

const headerSnapshotsByUrl = new Map<string, HeaderSnapshot>();
const recentNotifications = new Map<string, number>();
const recentAutomaticHandoffs = new Map<string, number>();
const recentAutomaticDownloadIds = new Map<string, number>();

function recordLog(
  level: LogLevel,
  category: LogCategory,
  message: string,
  durationMs?: number,
) {
  const entry: ExtensionLogEntry = {
    id: nextLogId++,
    ts: Date.now(),
    level,
    category,
    message,
    ...(durationMs !== undefined
      ? { durationMs: Math.max(0, Math.round(durationMs)) }
      : {}),
  };
  recentLogs.push(entry);
  if (recentLogs.length > MAX_LOG_ENTRIES) {
    recentLogs.splice(0, recentLogs.length - MAX_LOG_ENTRIES);
  }
}

function estimateHeaderCacheBytes() {
  let total = 0;
  for (const snapshot of headerSnapshotsByUrl.values()) {
    total += snapshot.estimatedBytes;
  }
  return total;
}

function getTelemetrySnapshot(): ExtensionTelemetrySnapshot {
  const now = Date.now();
  return {
    swStartedAt,
    swUptimeMs: Math.max(0, now - swStartedAt),
    swWakeCount,
    lastHydrateDurationMs: Math.round(lastHydrateDurationMs),
    webRequestAttached: headerCaptureEnabled,
    webRequestEventsTotal,
    webRequestLoopbackSkipped,
    webRequestFilteredOut,
    headerCacheSize: headerSnapshotsByUrl.size,
    headerCacheLimit: HEADER_SNAPSHOT_LIMIT,
    headerCacheEstimatedBytes: estimateHeaderCacheBytes(),
    healthChecksTotal,
    healthChecksFailed,
    lastHealthLatencyMs: Math.round(lastHealthLatencyMs),
    avgHealthLatencyMs:
      healthLatencySamples > 0
        ? Math.round(healthLatencySumMs / healthLatencySamples)
        : 0,
    lastPortScanMode,
    lastPortScanDurationMs: Math.round(lastPortScanDurationMs),
    totalPortsProbed,
    handoffsSucceeded,
    handoffsFailed,
    handoffsSkippedSmallFile,
    contextMenuDownloads,
  };
}

function collectLogsForPush(includeAll = false) {
  const candidates = includeAll
    ? recentLogs
    : recentLogs.filter((entry) => entry.id > lastPushedLogId);
  return candidates.slice(-MAX_LOGS_PER_PUSH);
}

function markLogsPushed(logs: ExtensionLogEntry[]) {
  if (logs.length === 0) return;
  const maxId = logs[logs.length - 1]?.id ?? lastPushedLogId;
  if (maxId > lastPushedLogId) {
    lastPushedLogId = maxId;
  }
}

async function incrementPersistentWakeCount() {
  try {
    const sessionStorage = (
      browser.storage as unknown as {
        session?: {
          get: (keys: Record<string, unknown>) => Promise<Record<string, unknown>>;
          set: (items: Record<string, unknown>) => Promise<void>;
        };
      }
    ).session;
    if (!sessionStorage) {
      return;
    }
    const stored = await sessionStorage.get({ [SESSION_WAKE_COUNT_KEY]: 0 });
    const prev = Number(stored[SESSION_WAKE_COUNT_KEY] ?? 0);
    swWakeCount = Number.isFinite(prev) && prev >= 0 ? Math.trunc(prev) + 1 : 1;
    await sessionStorage.set({ [SESSION_WAKE_COUNT_KEY]: swWakeCount });
  } catch {
    // Fallback to in-memory wake count when storage.session is unavailable.
  }
}

function pruneRecentEntries(cache: Map<string, number>, now = Date.now()) {
  for (const [key, expiresAt] of cache) {
    if (expiresAt > now) {
      break;
    }
    cache.delete(key);
  }
}

function rememberRecentEntry(
  cache: Map<string, number>,
  key: string,
  expiresAt: number,
) {
  cache.delete(key);
  cache.set(key, expiresAt);
  while (cache.size > MAX_RECENT_DEDUP_ENTRIES) {
    const oldestKey = cache.keys().next().value as string | undefined;
    if (oldestKey === undefined) {
      break;
    }
    cache.delete(oldestKey);
  }
}

function normalizeExtensionSettings(
  raw: Record<string, unknown>,
): ExtensionSettings {
  return {
    isConnected: raw[STORAGE_KEYS.isConnected] === true,
    popupLocale: String(
      raw[STORAGE_KEYS.popupLocale] ??
        STORAGE_DEFAULTS[STORAGE_KEYS.popupLocale],
    ),
    shouldDisableExtension: raw[STORAGE_KEYS.shouldDisableExtension] === true,
    enableAutomaticHandoff:
      raw[STORAGE_KEYS.enableAutomaticHandoff] !== false,
    enableContextMenus: raw[STORAGE_KEYS.enableContextMenus] !== false,
    showNotifications: raw[STORAGE_KEYS.showNotifications] !== false,
    showConnectionBadge: raw[STORAGE_KEYS.showConnectionBadge] !== false,
    desktopServicePort: normalizeDesktopServicePort(
      raw[STORAGE_KEYS.desktopServicePort],
    ),
    portMode: normalizePortMode(raw[STORAGE_KEYS.portMode]),
  };
}

async function getExtensionSettings(): Promise<ExtensionSettings> {
  if (cachedSettings) {
    return cachedSettings;
  }
  if (!settingsLoadPromise) {
    const versionAtStart = settingsVersion;
    settingsLoadPromise = browser.storage.local
      .get(STORAGE_DEFAULTS)
      .then((values) => {
        const normalized = normalizeExtensionSettings(values);
        if (settingsVersion === versionAtStart) {
          cachedSettings = normalized;
        }
        return normalized;
      })
      .finally(() => {
        settingsLoadPromise = null;
      });
  }
  return settingsLoadPromise;
}

function applySettingsChanges(
  changes: Record<string, { newValue?: unknown }>,
) {
  settingsVersion++;
  if (!cachedSettings) {
    return;
  }

  const nextRaw: Record<string, unknown> = {
    [STORAGE_KEYS.isConnected]: cachedSettings.isConnected,
    [STORAGE_KEYS.popupLocale]: cachedSettings.popupLocale,
    [STORAGE_KEYS.shouldDisableExtension]:
      cachedSettings.shouldDisableExtension,
    [STORAGE_KEYS.enableAutomaticHandoff]:
      cachedSettings.enableAutomaticHandoff,
    [STORAGE_KEYS.enableContextMenus]: cachedSettings.enableContextMenus,
    [STORAGE_KEYS.showNotifications]: cachedSettings.showNotifications,
    [STORAGE_KEYS.showConnectionBadge]: cachedSettings.showConnectionBadge,
    [STORAGE_KEYS.desktopServicePort]: cachedSettings.desktopServicePort,
    [STORAGE_KEYS.portMode]: cachedSettings.portMode,
  };
  let changed = false;

  for (const key of Object.keys(nextRaw)) {
    if (key in changes) {
      const nextValue = changes[key]?.newValue;
      nextRaw[key] =
        nextValue === undefined
          ? STORAGE_DEFAULTS[key as keyof typeof STORAGE_DEFAULTS]
          : nextValue;
      changed = true;
    }
  }

  if (changed) {
    cachedSettings = normalizeExtensionSettings(nextRaw);
  }
}

function buildAutomaticHandoffSignature(downloadItem: Record<string, any>) {
  const url = String(downloadItem.finalUrl || downloadItem.url || '').trim();
  const filename = String(downloadItem.filename || '').trim();
  const referer = String(downloadItem.referrer || '').trim();
  return `${url}::${filename}::${referer}`;
}

function dedupePorts(ports: Array<number | undefined>) {
  return [...new Set(ports.map((port) => normalizeDesktopServicePort(port)))];
}

function orderPortsByDistance(ports: number[], center: number) {
  return [...ports].sort((a, b) => {
    const diff = Math.abs(a - center) - Math.abs(b - center);
    return diff !== 0 ? diff : a - b;
  });
}

async function getStoredDesktopServicePort() {
  const settings = await getExtensionSettings();
  return settings.desktopServicePort;
}

async function persistDesktopServicePort(port: number) {
  // In 'fixed' or 'manual' mode, do not auto-update the stored port
  const settings = await getExtensionSettings();
  if (settings.portMode === 'fixed' || settings.portMode === 'manual') {
    return normalizeDesktopServicePort(port);
  }
  const normalizedPort = normalizeDesktopServicePort(port);
  if (settings.desktopServicePort === normalizedPort) {
    return normalizedPort;
  }
  settingsVersion++;
  if (cachedSettings) {
    cachedSettings = {
      ...cachedSettings,
      desktopServicePort: normalizedPort,
    };
  }
  await browser.storage.local.set({
    [STORAGE_KEYS.desktopServicePort]: normalizedPort,
  });
  return normalizedPort;
}

async function resolveDesktopServicePorts(
  preferredPort?: number,
  scanMode: PortScanMode = 'primary',
): Promise<{ primaryPorts: number[]; scanPorts: number[] }> {
  const settings = await getExtensionSettings();
  const mode = settings.portMode;

  // 'fixed' mode: always use the compiled default bridge port only
  if (mode === 'fixed') {
    return {
      primaryPorts: dedupePorts([DEFAULT_DESKTOP_SERVICE_PORT]),
      scanPorts: [],
    };
  }

  const storedPort =
    preferredPort === undefined
      ? settings.desktopServicePort
      : normalizeDesktopServicePort(preferredPort);

  // 'manual' mode: only try the user-specified stored port, no fallback probing
  if (mode === 'manual') {
    return {
      primaryPorts: dedupePorts([storedPort]),
      scanPorts: [],
    };
  }

  // 'auto' mode: always try stored port and default port first.
  const primaryPorts = dedupePorts([storedPort, DEFAULT_DESKTOP_SERVICE_PORT]);
  if (scanMode === 'primary') {
    return { primaryPorts, scanPorts: [] };
  }

  const allScanPorts = orderPortsByDistance(
    getAutoDiscoveryCandidatePorts(primaryPorts),
    DEFAULT_DESKTOP_SERVICE_PORT,
  );
  if (scanMode === 'nearby') {
    return {
      primaryPorts,
      scanPorts: allScanPorts.filter(
        (port) =>
          Math.abs(port - DEFAULT_DESKTOP_SERVICE_PORT) <=
          NEARBY_SCAN_PORT_RANGE,
      ),
    };
  }

  return { primaryPorts, scanPorts: allScanPorts };
}

let pairKeyPromise: Promise<CryptoKey> | undefined;

function getPairKey() {
  return pairKeyPromise ??= (async () => {
    let bridgePairKey: unknown;
    try {
      bridgePairKey = await browser.runtime.sendNativeMessage('dev.zzbuaoye.hanabi', {});
    } catch {
      // Existing manually paired profiles can still use an older desktop build.
      ({ bridgePairKey } = await browser.storage.local.get('bridgePairKey'));
    }
    if (typeof bridgePairKey !== 'string') throw new Error('Pair this extension in its options');
    return crypto.subtle.importKey('raw', decodeBase64(bridgePairKey), 'AES-GCM', false, ['encrypt', 'decrypt']);
  })().catch(error => {
    pairKeyPromise = undefined;
    throw error;
  });
}

function decodeBase64(value: string) {
  return Uint8Array.from(atob(value), ch => ch.charCodeAt(0));
}

function encodeBase64(bytes: Uint8Array) {
  let binary = '';
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary);
}

async function fetchSinglePortJson<T extends DesktopBridgeResponse>(
  candidatePort: number,
  path: string,
  init: RequestInit | undefined,
  timeoutMs: number,
  externalSignal?: AbortSignal,
): Promise<{ data: T; port: number }> {
  const controller = new AbortController();
  const abortFromExternal = () => controller.abort();
  if (externalSignal) {
    if (externalSignal.aborted) {
      controller.abort();
    } else {
      externalSignal.addEventListener('abort', abortFromExternal, {
        once: true,
      });
    }
  }

  const timeoutId = setTimeout(() => {
    controller.abort();
  }, timeoutMs);

  totalPortsProbed++;

  try {
    const key = await getPairKey();
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const nonce = encodeBase64(iv);
    const time = Date.now();
    const context = `${path}|${time}|${nonce}`;
    const encoder = new TextEncoder();
    const ciphertext = await crypto.subtle.encrypt({
      name: 'AES-GCM', iv, additionalData: encoder.encode('request|' + context),
    }, key, encoder.encode(String(init?.body ?? '{}')));
    const response = await fetch(`${getHanabiDesktopServiceUrl(candidatePort)}${path}`, {
      method: 'POST', redirect: 'error', signal: controller.signal,
      headers: { 'Content-Type': 'application/json', 'X-Hanabi-Envelope': '1' },
      body: JSON.stringify({ nonce, time, data: encodeBase64(new Uint8Array(ciphertext)) }),
    });
    if (response.status === 403) pairKeyPromise = undefined;
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    const reply = await response.json();
    const plaintext = await crypto.subtle.decrypt({
      name: 'AES-GCM', iv: decodeBase64(reply.nonce),
      additionalData: encoder.encode('response|' + context),
    }, key, decodeBase64(reply.data));
    const data = JSON.parse(new TextDecoder().decode(plaintext)) as T;
    const resolvedPort = normalizeDesktopServicePort(
      data.api_port ?? candidatePort,
    );

    return {
      data,
      port: resolvedPort,
    };
  } finally {
    clearTimeout(timeoutId);
    if (externalSignal) {
      externalSignal.removeEventListener('abort', abortFromExternal);
    }
  }
}

async function fetchDesktopJson<T extends DesktopBridgeResponse>(
  path: string,
  init?: RequestInit,
  options: FetchDesktopOptions = {},
) {
  const startedAt = Date.now();
  const scanMode = options.portScan ?? 'primary';
  const timeoutMs = options.timeoutMs ?? DESKTOP_REQUEST_TIMEOUT;
  await getPairKey();
  const { primaryPorts, scanPorts } = await resolveDesktopServicePorts(
    options.preferredPort,
    scanMode,
  );
  const firstPrimaryPort = primaryPorts[0];
  let lastError: unknown = null;

  for (const candidatePort of primaryPorts) {
    try {
      const result = await fetchSinglePortJson<T>(
        candidatePort,
        path,
        init,
        timeoutMs,
      );
      if (result.port !== candidatePort || result.port !== firstPrimaryPort) {
        await persistDesktopServicePort(result.port);
        recordLog(
          'info',
          'network',
          `Switched desktop bridge port to ${result.port}`,
          Date.now() - startedAt,
        );
      }
      if (path === '/health') {
        lastPortScanMode = scanMode;
        lastPortScanDurationMs = Date.now() - startedAt;
      }
      return result;
    } catch (error) {
      lastError = error;
    }
  }

  // Probe fallback ports in small parallel batches and abort siblings on first hit.
  const scanTimeoutMs = Math.min(timeoutMs, DESKTOP_HEALTH_REQUEST_TIMEOUT);
  for (let i = 0; i < scanPorts.length; i += PORT_SCAN_CONCURRENCY) {
    const batch = scanPorts.slice(i, i + PORT_SCAN_CONCURRENCY);
    const batchAbort = new AbortController();

    try {
      const result = await Promise.any(
        batch.map(async (candidatePort) => {
          const hit = await fetchSinglePortJson<T>(
            candidatePort,
            path,
            init,
            scanTimeoutMs,
            batchAbort.signal,
          );
          batchAbort.abort();
          return hit;
        }),
      );

      if (result.port !== firstPrimaryPort) {
        await persistDesktopServicePort(result.port);
        recordLog(
          'info',
          'network',
          `Discovered desktop bridge on port ${result.port} (${scanMode} scan)`,
          Date.now() - startedAt,
        );
      }
      if (path === '/health') {
        lastPortScanMode = scanMode;
        lastPortScanDurationMs = Date.now() - startedAt;
      }
      return result;
    } catch (error) {
      lastError = error;
    }
  }

  if (path === '/health') {
    lastPortScanMode = scanMode;
    lastPortScanDurationMs = Date.now() - startedAt;
  }

  throw lastError ?? new Error(`Failed to reach Hanabi desktop service: ${path}`);
}

function isSupportedUrl(url: string | undefined | null) {
  return typeof url === 'string' && /^https?:\/\//i.test(url);
}

function isLoopbackUrl(url: string) {
  return /^https?:\/\/(127\.0\.0\.1|localhost|\[::1\])(?::\d+)?(?:\/|$)/i.test(
    url,
  );
}

function normalizeUrl(url: string | undefined | null) {
  const text = String(url ?? '').trim();
  if (!text) {
    return '';
  }

  try {
    const parsed = new URL(text);
    parsed.hash = '';
    return parsed.toString();
  } catch {
    return text.split('#', 1)[0] ?? text;
  }
}

function sanitizeFilename(value: string | undefined | null) {
  return String(value ?? '')
    .replace(/[<>:"/\\|?*\u0000-\u001F]/g, '_')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 160);
}

function basename(value: string | undefined | null) {
  const text = String(value ?? '').trim();
  if (!text) {
    return '';
  }

  const normalized = text.replace(/\\/g, '/');
  const lastSegment = normalized.split('/').filter(Boolean).pop() ?? normalized;
  return sanitizeFilename(lastSegment);
}

function inferFilenameFromUrl(url: string, fallback = 'download') {
  try {
    const parsed = new URL(url);
    const lastSegment = parsed.pathname.split('/').filter(Boolean).pop();
    if (lastSegment) {
      return basename(decodeURIComponent(lastSegment)) || fallback;
    }
  } catch {
    // Ignore invalid URL parsing.
  }

  return sanitizeFilename(fallback) || 'download';
}

function inferPageFilename(url: string, title: string) {
  const safeTitle = sanitizeFilename(title);
  if (safeTitle) {
    return `${safeTitle}.html`;
  }
  return `${inferFilenameFromUrl(url, 'page')}.html`;
}

function normalizeHeaders(
  headers: Array<{ name?: string; value?: string }> | undefined,
): { headers: HeaderRecord; totalChars: number; supportsRange: boolean } {
  const result: HeaderRecord = {};
  let totalChars = 0;
  let supportsRange = false;

  for (const header of headers ?? []) {
    const name = String(header.name ?? '').trim().toLowerCase();
    if (!name) {
      continue;
    }
    if (name === 'range') {
      supportsRange = true;
      continue;
    }
    if (!CAPTURED_HEADER_NAMES.has(name)) {
      continue;
    }

    const value = String(header.value ?? '').trim();
    if (!value || value.length > MAX_HEADER_VALUE_LENGTH) {
      continue;
    }

    const entryChars = name.length + value.length;
    if (totalChars + entryChars > MAX_HEADER_TOTAL_CHARS) {
      continue;
    }

    result[name] = value;
    totalChars += entryChars;
  }

  return { headers: result, totalChars, supportsRange };
}

function pruneHeaderSnapshots(now = Date.now()) {
  if (now - lastPruneTime > PRUNE_INTERVAL) {
    for (const [url, snapshot] of headerSnapshotsByUrl) {
      if (now - snapshot.capturedAt > HEADER_SNAPSHOT_TTL) {
        headerSnapshotsByUrl.delete(url);
      }
    }
    lastPruneTime = now;
  }

  while (headerSnapshotsByUrl.size > HEADER_SNAPSHOT_LIMIT) {
    const firstKey = headerSnapshotsByUrl.keys().next().value as
      | string
      | undefined;
    if (!firstKey) {
      break;
    }
    headerSnapshotsByUrl.delete(firstKey);
  }
}

function rememberHeaderSnapshot(
  url: string,
  headers: HeaderRecord,
  supportsRange: boolean,
  totalChars: number,
) {
  const normalizedUrl = normalizeUrl(url);
  if (!normalizedUrl) {
    return;
  }

  const now = Date.now();
  // Refresh insertion order for LRU eviction.
  headerSnapshotsByUrl.delete(normalizedUrl);
  headerSnapshotsByUrl.set(normalizedUrl, {
    headers,
    capturedAt: now,
    supportsRange,
    estimatedBytes: (normalizedUrl.length + totalChars) * 2,
  });
  pruneHeaderSnapshots(now);
}

function resolveHeadersForUrl(url: string) {
  const normalizedUrl = normalizeUrl(url);
  if (!normalizedUrl) {
    return { headers: {}, supportsRange: false };
  }

  const snapshot = headerSnapshotsByUrl.get(normalizedUrl);
  if (!snapshot) {
    return { headers: {}, supportsRange: false };
  }

  if (Date.now() - snapshot.capturedAt > HEADER_SNAPSHOT_TTL) {
    headerSnapshotsByUrl.delete(normalizedUrl);
    return { headers: {}, supportsRange: false };
  }

  return {
    headers: { ...snapshot.headers },
    supportsRange: snapshot.supportsRange,
  };
}

async function getDisableState() {
  const settings = await getExtensionSettings();
  return settings.shouldDisableExtension;
}

async function shouldShowNotifications() {
  const settings = await getExtensionSettings();
  return settings.showNotifications;
}

function handleRequestHeaders(details: Record<string, any>) {
  webRequestEventsTotal++;
  const url = typeof details.url === 'string' ? details.url : '';
  if (!url || isLoopbackUrl(url)) {
    webRequestLoopbackSkipped++;
    return;
  }

  const requestHeaders = details.requestHeaders as
    | Array<{ name?: string; value?: string }>
    | undefined;
  const { headers, totalChars, supportsRange } =
    normalizeHeaders(requestHeaders);

  if (!supportsRange && Object.keys(headers).length === 0) {
    webRequestFilteredOut++;
    return;
  }

  rememberHeaderSnapshot(url, headers, supportsRange, totalChars);
}

const onSendHeadersListener = (details: Record<string, any>) => {
  handleRequestHeaders(details);
};

async function syncHeaderCaptureListener(override?: {
  disabled?: boolean;
  automaticHandoff?: boolean;
  connected?: boolean;
}) {
  let disabled = override?.disabled;
  let automaticHandoff = override?.automaticHandoff;
  let connected = override?.connected;

  if (
    disabled === undefined ||
    automaticHandoff === undefined ||
    connected === undefined
  ) {
    const settings = await getExtensionSettings();
    disabled ??= settings.shouldDisableExtension;
    automaticHandoff ??= settings.enableAutomaticHandoff;
    connected ??= settings.isConnected;
  }

  const shouldEnable = !disabled && automaticHandoff && connected;
  if (shouldEnable === headerCaptureEnabled) {
    return;
  }

  if (shouldEnable) {
    try {
      browser.webRequest.onSendHeaders.addListener(
        onSendHeadersListener as Parameters<
          typeof browser.webRequest.onSendHeaders.addListener
        >[0],
        HEADER_CAPTURE_FILTER,
        getOnSendHeadersExtraInfoSpec(),
      );
      headerCaptureEnabled = true;
      recordLog(
        'info',
        'webRequest',
        'Attached scoped onSendHeaders listener (main_frame/sub_frame/object)',
      );
    } catch (error) {
      recordLog(
        'error',
        'webRequest',
        `Failed to attach onSendHeaders: ${String(error)}`,
      );
    }
  } else {
    try {
      browser.webRequest.onSendHeaders.removeListener(
        onSendHeadersListener as Parameters<
          typeof browser.webRequest.onSendHeaders.removeListener
        >[0],
      );
    } catch (error) {
      console.warn('Failed to detach webRequest listener', error);
    }
    const cleared = headerSnapshotsByUrl.size;
    headerCaptureEnabled = false;
    headerSnapshotsByUrl.clear();
    recordLog(
      'info',
      'webRequest',
      `Detached onSendHeaders listener for idle savings (cleared ${cleared} cached entries)`,
    );
  }
}

async function syncConnectionBadge() {
  const settings = await getExtensionSettings();
  const showBadge = settings.showConnectionBadge;
  const connected = settings.isConnected;
  const badgeKey = `${showBadge}:${connected}`;
  if (lastAppliedBadgeKey === badgeKey) {
    return;
  }

  lastAppliedBadgeKey = badgeKey;
  if (!showBadge) {
    await browser.action.setBadgeText({ text: '' });
    return;
  }

  await browser.action.setBadgeBackgroundColor({
    color: connected ? '#6CCB5F' : '#FF6B6B',
  });
  await browser.action.setBadgeText({ text: connected ? '√' : '×' });
}

async function updateConnectionStatus(connected: boolean) {
  if (lastPersistedConnectionStatus === connected) {
    await syncHeaderCaptureListener({ connected });
    return;
  }

  lastPersistedConnectionStatus = connected;
  settingsVersion++;
  if (cachedSettings) {
    cachedSettings = {
      ...cachedSettings,
      isConnected: connected,
    };
  }
  await browser.storage.local.set({
    [STORAGE_KEYS.isConnected]: connected,
  });
  await syncConnectionBadge();
  await syncHeaderCaptureListener({ connected });
}

async function persistPopupLocale(locale: string | undefined) {
  if (!locale || lastPersistedPopupLocale === locale) {
    return;
  }

  lastPersistedPopupLocale = locale;
  settingsVersion++;
  if (cachedSettings) {
    cachedSettings = {
      ...cachedSettings,
      popupLocale: locale,
    };
  }
  await browser.storage.local.set({
    [STORAGE_KEYS.popupLocale]: locale,
  });
}

function normalizeSmallFileThreshold(value: unknown) {
  const parsed = Number(value);
  if (!Number.isFinite(parsed) || parsed <= 0) {
    return DEFAULT_BROWSER_SMALL_FILE_THRESHOLD;
  }
  return Math.min(
    Math.max(Math.trunc(parsed), 1024 * 1024),
    512 * 1024 * 1024,
  );
}

function rememberDesktopHandoffPolicy(data: DesktopHealthResponse | undefined) {
  lastDesktopHandoffPolicy = {
    mode: normalizeBrowserDownloadHandlingMode(
      data?.browser_download_handling_mode,
    ),
    smallFileThreshold: normalizeSmallFileThreshold(
      data?.browser_download_small_file_threshold,
    ),
  };
}

function getDeviceInfo() {
  return {
    browser: browserDisplayName,
    browserKind,
    extensionId: browser.runtime.id,
    extensionVersion: browser.runtime.getManifest().version,
    os: globalThis.navigator?.platform ?? 'unknown',
    userAgent: globalThis.navigator?.userAgent ?? '',
    deviceType: 'browser_extension',
  };
}

async function sendDesktopHeartbeat(preferredPort?: number) {
  const logsToPush = collectLogsForPush(false);
  const result = await fetchDesktopJson<HeartbeatResponse>(
    '/stats/heartbeat',
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        session_id: sessionId,
        device_fingerprint: `${browserKind}:${browser.runtime.id}`,
        device_info: getDeviceInfo(),
        telemetry: getTelemetrySnapshot(),
        logs: logsToPush,
      }),
    },
    {
      preferredPort,
      portScan: 'primary',
      timeoutMs: DESKTOP_REQUEST_TIMEOUT,
    },
  );
  markLogsPushed(logsToPush);
  return result;
}

async function performTelemetryPushOnce(includeAllLogs: boolean) {
  const logsToPush = collectLogsForPush(includeAllLogs);
  try {
    await fetchDesktopJson<HeartbeatResponse>(
      '/extension/telemetry',
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          session_id: sessionId,
          device_fingerprint: `${browserKind}:${browser.runtime.id}`,
          device_info: getDeviceInfo(),
          telemetry: getTelemetrySnapshot(),
          logs: logsToPush,
        }),
      },
      {
        portScan: 'primary',
        timeoutMs: DESKTOP_REQUEST_TIMEOUT,
      },
    );
    markLogsPushed(logsToPush);
    return true;
  } catch {
    return false;
  }
}

function scheduleTelemetryPush(includeAllLogs = false) {
  if (includeAllLogs) {
    telemetryPushPendingIncludeAll = true;
  }
  if (telemetryPushInFlight) {
    telemetryPushPending = true;
    return;
  }
  if (telemetryPushTimer !== null) {
    return;
  }
  telemetryPushTimer = setTimeout(() => {
    telemetryPushTimer = null;
    const nextIncludeAll = telemetryPushPendingIncludeAll;
    telemetryPushPendingIncludeAll = false;
    void pushTelemetryToDesktop(nextIncludeAll);
  }, TELEMETRY_PUSH_COALESCE_MS);
}

async function pushTelemetryToDesktop(includeAllLogs = false): Promise<boolean> {
  if (includeAllLogs) {
    telemetryPushPendingIncludeAll = true;
  }

  if (telemetryPushInFlight) {
    telemetryPushPending = true;
    const currentResult = await telemetryPushInFlight;
    if (!includeAllLogs) {
      return currentResult;
    }
    if (telemetryPushInFlight) {
      return telemetryPushInFlight;
    }
  }

  if (telemetryPushTimer !== null) {
    clearTimeout(telemetryPushTimer);
    telemetryPushTimer = null;
  }

  const shouldIncludeAll = includeAllLogs || telemetryPushPendingIncludeAll;
  telemetryPushPending = false;
  telemetryPushPendingIncludeAll = false;

  const task = performTelemetryPushOnce(shouldIncludeAll).finally(() => {
    telemetryPushInFlight = null;
    if (telemetryPushPending || telemetryPushPendingIncludeAll) {
      const followUpIncludeAll = telemetryPushPendingIncludeAll;
      telemetryPushPending = false;
      telemetryPushPendingIncludeAll = false;
      scheduleTelemetryPush(followUpIncludeAll);
    }
  });
  telemetryPushInFlight = task;
  return task;
}

async function maybeSendDesktopHeartbeat(
  preferredPort?: number,
  force = false,
) {
  const now = Date.now();
  if (!force && now - lastHeartbeatAt < HEARTBEAT_MIN_INTERVAL) {
    return;
  }

  await sendDesktopHeartbeat(preferredPort);
  lastHeartbeatAt = Date.now();
}

async function checkConnection(options: ConnectionCheckOptions = {}) {
  const now = Date.now();
  const baseCacheTtl = lastConnectionCheck?.connected
    ? CONNECTED_CHECK_CACHE_TTL
    : DISCONNECTED_CHECK_CACHE_TTL;
  const cacheTtl =
    options.maxAgeMs !== undefined
      ? Math.min(baseCacheTtl, Math.max(0, options.maxAgeMs))
      : baseCacheTtl;
  if (
    !options.force &&
    lastConnectionCheck &&
    now - lastConnectionCheck.checkedAt < cacheTtl
  ) {
    return lastConnectionCheck.connected;
  }

  const portScan = options.portScan ?? 'primary';

  while (connectionCheckPromise) {
    const inFlightMode = connectionCheckScanMode;
    const inFlightResult = await connectionCheckPromise;
    if (
      inFlightResult ||
      PORT_SCAN_RANK[portScan] <= PORT_SCAN_RANK[inFlightMode]
    ) {
      return inFlightResult;
    }
  }

  connectionCheckScanMode = portScan;
  connectionCheckPromise = (async () => {
    const checkedAt = Date.now();
    healthChecksTotal++;

    try {
      const { data, port } = await fetchDesktopJson<DesktopHealthResponse>(
        '/health',
        undefined,
        {
          portScan,
          timeoutMs: DESKTOP_HEALTH_REQUEST_TIMEOUT,
        },
      );
      const elapsed = Date.now() - checkedAt;
      lastHealthLatencyMs = elapsed;
      healthLatencySumMs += elapsed;
      healthLatencySamples++;

      const connected = data.status === 'ok';
      lastConnectionCheck = { checkedAt, connected };
      if (connected) {
        rememberDesktopHandoffPolicy(data);
        if (elapsed > 250) {
          recordLog(
            'warn',
            'network',
            `Slow bridge health check on port ${port} (${portScan})`,
            elapsed,
          );
        }
      }
      if (connected && options.sendHeartbeat) {
        await maybeSendDesktopHeartbeat(port);
      }
      await updateConnectionStatus(connected);
      await persistPopupLocale(data.locale);
      return connected;
    } catch {
      const elapsed = Date.now() - checkedAt;
      healthChecksFailed++;
      lastHealthLatencyMs = elapsed;
      if (lastPersistedConnectionStatus !== false) {
        recordLog(
          'warn',
          'network',
          `Desktop bridge unreachable (${portScan} scan)`,
          elapsed,
        );
      }
      lastConnectionCheck = { checkedAt, connected: false };
      await updateConnectionStatus(false);
      return false;
    } finally {
      connectionCheckPromise = null;
      connectionCheckScanMode = 'primary';
    }
  })();

  return connectionCheckPromise;
}

async function getConnectionSnapshot(
  options: { force?: boolean; portScan?: PortScanMode } = {},
) {
  const force = options.force === true;
  const portScan: PortScanMode =
    options.portScan === 'full' ||
    options.portScan === 'nearby' ||
    options.portScan === 'primary'
      ? options.portScan
      : force
        ? 'full'
        : 'primary';
  const connected = await checkConnection({
    force,
    portScan,
  }).catch(() => false);
  const settings = await getExtensionSettings();
  return {
    status: connected ? 'connected' : 'disconnected',
    apiPort: settings.desktopServicePort,
    locale: settings.popupLocale,
    browserDownloadHandlingMode: lastDesktopHandoffPolicy.mode,
    browserDownloadSmallFileThreshold:
      lastDesktopHandoffPolicy.smallFileThreshold,
    telemetry: getTelemetrySnapshot(),
  };
}

async function getDiagnosticsSnapshot() {
  const desktopServicePort = await getStoredDesktopServicePort();
  return {
    connected: lastPersistedConnectionStatus === true,
    apiPort: desktopServicePort,
    telemetry: getTelemetrySnapshot(),
    logs: [...recentLogs].reverse(),
  };
}

async function createNotification(message: string) {
  if (!(await shouldShowNotifications())) {
    return;
  }

  const now = Date.now();
  pruneRecentEntries(recentNotifications, now);
  const cacheKey = message.trim();
  if (cacheKey) {
    const duplicateUntil = recentNotifications.get(cacheKey);
    if (duplicateUntil && duplicateUntil > now) {
      return;
    }
    rememberRecentEntry(
      recentNotifications,
      cacheKey,
      now + NOTIFICATION_DEDUP_TTL,
    );
  }

  try {
    await browser.notifications.create({
      type: 'basic',
      iconUrl: browser.runtime.getURL('/icon/128.png'),
      title: EXTENSION_NOTIFICATION_TITLE,
      message,
    });
  } catch (error) {
    console.warn('Notification failed', error);
  }
}

function buildPayloadFromHeaders(
  url: string,
  filename: string,
  headers: HeaderRecord,
  referer = '',
): DownloadPayload {
  const normalizedReferer = isSupportedUrl(referer)
    ? referer
    : headers.referer ?? '';

  return {
    url,
    filename: sanitizeFilename(filename) || inferFilenameFromUrl(url),
    referer: normalizedReferer,
    user_agent: headers['user-agent'] ?? globalThis.navigator?.userAgent ?? '',
    cookies: headers.cookie ?? '',
    headers,
    from_browser: true,
    browser: browserKind,
  };
}

function readPositiveNumber(value: unknown) {
  const parsed = Number(value);
  if (!Number.isFinite(parsed) || parsed <= 0) {
    return undefined;
  }
  return Math.trunc(parsed);
}

function readDownloadItemSize(downloadItem: Record<string, any>) {
  const fileSize = readPositiveNumber(downloadItem.fileSize);
  const totalBytes = readPositiveNumber(downloadItem.totalBytes);
  return {
    fileSize,
    totalBytes,
    bestSize: fileSize ?? totalBytes,
  };
}

function isBrowserDangerSafe(downloadItem: Record<string, any>) {
  const danger = String(downloadItem.danger ?? '').trim().toLowerCase();
  return (
    danger === '' ||
    danger === 'safe' ||
    danger === 'accepted' ||
    danger === 'allowlistedbypolicy'
  );
}

function shouldLetBrowserKeepDownload(
  downloadItem: Record<string, any>,
  policy: DesktopHandoffPolicy,
) {
  if (!isBrowserDangerSafe(downloadItem)) {
    return true;
  }

  if (policy.mode !== 'small_files_to_browser') {
    return false;
  }

  const { bestSize } = readDownloadItemSize(downloadItem);
  return bestSize !== undefined && bestSize <= policy.smallFileThreshold;
}

function attachDownloadMetadata(
  payload: DownloadPayload,
  downloadItem: Record<string, any>,
) {
  const { fileSize, totalBytes } = readDownloadItemSize(downloadItem);
  if (fileSize !== undefined) {
    payload.file_size = fileSize;
  }
  if (totalBytes !== undefined) {
    payload.total_bytes = totalBytes;
  }

  const mime = String(downloadItem.mime ?? '').trim();
  if (mime) {
    payload.mime = mime;
  }

  const danger = String(downloadItem.danger ?? '').trim();
  if (danger) {
    payload.danger = danger;
  }

  return payload;
}

async function withDesktopHandoffSlot<T>(task: () => Promise<T>): Promise<T> {
  if (activeDesktopHandoffs >= MAX_CONCURRENT_DESKTOP_HANDOFFS) {
    await new Promise<void>((resolve) => {
      pendingDesktopHandoffResolvers.push(resolve);
    });
  } else {
    activeDesktopHandoffs++;
  }

  try {
    return await task();
  } finally {
    if (pendingDesktopHandoffHead < pendingDesktopHandoffResolvers.length) {
      const next = pendingDesktopHandoffResolvers[pendingDesktopHandoffHead++];
      if (pendingDesktopHandoffHead === pendingDesktopHandoffResolvers.length) {
        pendingDesktopHandoffResolvers.length = 0;
        pendingDesktopHandoffHead = 0;
      }
      next?.();
    } else {
      activeDesktopHandoffs--;
    }
  }
}

async function sendDownloadToHanabi(
  payload: DownloadPayload,
  options: { notifyOnSuccess?: boolean; skipConnectionCheck?: boolean } = {},
) {
  const _notifyOnSuccess = options.notifyOnSuccess ?? false;
  void _notifyOnSuccess;

  if (!options.skipConnectionCheck) {
    const connected = await checkConnection({ portScan: 'primary' });
    if (!connected) {
      handoffsFailed++;
      recordLog('warn', 'download', `Handoff aborted (offline): ${payload.filename}`);
      await createNotification('Hanabi desktop client is disconnected.');
      return { success: false, error: 'disconnected' };
    }
  }

  return withDesktopHandoffSlot(async () => {
    const startedAt = Date.now();
    try {
      const { data } = await fetchDesktopJson<
        DesktopBridgeResponse & {
          success?: boolean;
          error?: string;
        }
      >(
        '/download/add',
        {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({ ...payload, request_id: crypto.randomUUID() }),
        },
        {
          portScan: 'primary',
          timeoutMs: DESKTOP_REQUEST_TIMEOUT,
        },
      );
      const elapsed = Date.now() - startedAt;
      if (data.success) {
        handoffsSucceeded++;
        recordLog('info', 'download', `Handed off: ${payload.filename}`, elapsed);
        scheduleTelemetryPush(false);
        return { success: true };
      }

      handoffsFailed++;
      recordLog(
        'error',
        'download',
        `Desktop rejected ${payload.filename}: ${data.error ?? 'Unknown error'}`,
        elapsed,
      );
      await createNotification(
        `Failed to add download: ${data.error ?? 'Unknown error'}`,
      );
      return { success: false, error: data.error ?? 'unknown_error' };
    } catch (error) {
      lastConnectionCheck = null;
      handoffsFailed++;
      recordLog(
        'error',
        'download',
        `Failed sending ${payload.filename}: ${String(error)}`,
        Date.now() - startedAt,
      );
      await createNotification(`Error sending download: ${String(error)}`);
      return { success: false, error: String(error) };
    }
  });
}

function isEligibleAutomaticDownloadCandidate(
  downloadItem: Record<string, any>,
) {
  const downloadUrl = String(
    downloadItem.finalUrl || downloadItem.url || '',
  ).trim();
  if (!isSupportedUrl(downloadUrl)) {
    return false;
  }

  if (
    downloadItem.byExtensionId &&
    downloadItem.byExtensionId === browser.runtime.id
  ) {
    return false;
  }

  return true;
}

async function getCookieHeader(url: string) {
  try {
    const cookies = await browser.cookies.getAll({ url });
    return cookies.map((cookie) => `${cookie.name}=${cookie.value}`).join('; ');
  } catch (error) {
    console.warn('Failed to read cookies', error);
    return '';
  }
}

async function handoffAutomaticDownload(
  downloadItem: Record<string, any>,
  options: { eraseFromHistory?: boolean } = {},
) {
  // Fast synchronous filter before any dedup, storage read, or health probe.
  if (!isEligibleAutomaticDownloadCandidate(downloadItem)) {
    return;
  }

  if (
    cachedSettings &&
    (cachedSettings.shouldDisableExtension ||
      !cachedSettings.enableAutomaticHandoff)
  ) {
    return;
  }

  const now = Date.now();
  pruneRecentEntries(recentAutomaticHandoffs, now);
  pruneRecentEntries(recentAutomaticDownloadIds, now);

  const downloadId = String(downloadItem.id ?? '').trim();
  if (downloadId) {
    const duplicateIdUntil = recentAutomaticDownloadIds.get(downloadId);
    if (duplicateIdUntil && duplicateIdUntil > now) {
      return;
    }
    rememberRecentEntry(
      recentAutomaticDownloadIds,
      downloadId,
      now + AUTO_HANDOFF_ID_DEDUP_TTL,
    );
  }

  const handoffSignature = buildAutomaticHandoffSignature(downloadItem);
  const duplicateUntil = recentAutomaticHandoffs.get(handoffSignature);
  if (duplicateUntil && duplicateUntil > now) {
    return;
  }
  rememberRecentEntry(
    recentAutomaticHandoffs,
    handoffSignature,
    now + AUTO_HANDOFF_DEDUP_TTL,
  );

  const settings = await getExtensionSettings();
  if (settings.shouldDisableExtension || !settings.enableAutomaticHandoff) {
    return;
  }

  const connected = await checkConnection({
    portScan: 'primary',
    maxAgeMs:
      lastConnectionCheck?.connected === true
        ? AUTO_HANDOFF_CONNECTED_RECHECK_TTL
        : undefined,
  });
  if (!connected) {
    return;
  }

  if (shouldLetBrowserKeepDownload(downloadItem, lastDesktopHandoffPolicy)) {
    handoffsSkippedSmallFile++;
    recordLog(
      'info',
      'download',
      `Kept in browser by policy: ${basename(downloadItem.filename) || 'file'}`,
    );
    return;
  }

  const downloadUrl = String(downloadItem.finalUrl || downloadItem.url || '');
  const filename =
    basename(downloadItem.filename) ||
    inferFilenameFromUrl(
      downloadUrl,
      downloadItem.id ? `download-${downloadItem.id}` : 'download',
    );
  const resolved = resolveHeadersForUrl(downloadUrl);
  const headers: HeaderRecord = { ...resolved.headers };

  if (!headers.referer && downloadItem.referrer) {
    headers.referer = downloadItem.referrer;
  }
  if (!headers['user-agent'] && globalThis.navigator?.userAgent) {
    headers['user-agent'] = globalThis.navigator.userAgent;
  }
  // On-demand cookie lookup covers cases where the service worker woke up directly
  // from downloads.onDeterminingFilename without a prior webRequest snapshot.
  if (!headers.cookie) {
    const cookies = await getCookieHeader(downloadUrl);
    if (cookies) {
      headers.cookie = cookies;
    }
  }

  const accepted = await sendDownloadToHanabi(
    attachDownloadMetadata(
      buildPayloadFromHeaders(
        downloadUrl,
        filename,
        headers,
        downloadItem.referrer ?? '',
      ),
      downloadItem,
    ),
    { skipConnectionCheck: true },
  );
  if (!accepted.success) return;
  try {
    await browser.downloads.cancel(downloadItem.id);
  } catch (error) {
    recordLog(
      'warn',
      'download',
      `Browser download cancel failed for ${filename}: ${String(error)}`,
    );
    return;
  }

  if (options.eraseFromHistory) {
    try {
      await browser.downloads.erase({ id: downloadItem.id });
    } catch (error) {
      console.warn('Failed to erase browser download history item', error);
    }
  }
}

async function buildContextPayload(
  info: Record<string, any>,
  tab?: Record<string, any>,
) {
  let url = '';
  let filename = '';

  switch (info.menuItemId) {
    case MENU_IDS.link:
      url = info.linkUrl ?? '';
      filename = inferFilenameFromUrl(url);
      break;
    case MENU_IDS.image:
    case MENU_IDS.audio:
    case MENU_IDS.video:
      url = info.srcUrl ?? '';
      filename = inferFilenameFromUrl(url, 'media');
      break;
    case MENU_IDS.page:
      url = info.pageUrl ?? tab?.url ?? '';
      filename = inferPageFilename(url, tab?.title ?? '');
      break;
    default:
      return null;
  }

  if (!isSupportedUrl(url)) {
    return null;
  }

  const referer = info.pageUrl ?? info.frameUrl ?? tab?.url ?? '';
  const cookies = await getCookieHeader(url);
  const headers: HeaderRecord = {
    ...resolveHeadersForUrl(url).headers,
  };

  if (isSupportedUrl(referer)) {
    headers.referer = referer;
  }
  if (cookies) {
    headers.cookie = cookies;
  }

  return buildPayloadFromHeaders(url, filename, headers, referer);
}

async function handleContextMenuAction(
  info: Record<string, any>,
  tab?: Record<string, any>,
) {
  if (await getDisableState()) {
    await createNotification('Extension is disabled.');
    return;
  }

  const payload = await buildContextPayload(info, tab);
  if (!payload) {
    await createNotification(
      'Only HTTP and HTTPS resources can be sent to Hanabi.',
    );
    return;
  }

  contextMenuDownloads++;
  await sendDownloadToHanabi(payload, { notifyOnSuccess: true });
}

async function ensureContextMenus() {
  const menuItems = [
    {
      id: MENU_IDS.link,
      title: 'Download link with Hanabi',
      contexts: ['link'] as ['link'],
    },
    {
      id: MENU_IDS.image,
      title: 'Download image with Hanabi',
      contexts: ['image'] as ['image'],
    },
    {
      id: MENU_IDS.audio,
      title: 'Download audio with Hanabi',
      contexts: ['audio'] as ['audio'],
    },
    {
      id: MENU_IDS.video,
      title: 'Download video with Hanabi',
      contexts: ['video'] as ['video'],
    },
    {
      id: MENU_IDS.page,
      title: 'Download current page with Hanabi',
      contexts: ['page'] as ['page'],
    },
  ] satisfies Array<Parameters<typeof browser.contextMenus.create>[0]>;

  for (const item of menuItems) {
    try {
      await browser.contextMenus.create(item);
    } catch (error) {
      console.warn('Failed to create context menu', error);
    }
  }
}

async function removeContextMenus() {
  try {
    await browser.contextMenus.removeAll();
  } catch (error) {
    console.warn('Failed to clear context menus', error);
  }
}

async function syncContextMenusNow() {
  const settings = await getExtensionSettings();

  await removeContextMenus();

  if (!settings.enableContextMenus) {
    return;
  }

  await ensureContextMenus();
}

function scheduleContextMenuSync() {
  contextMenuSyncPromise = contextMenuSyncPromise
    .catch(() => undefined)
    .then(() => syncContextMenusNow());

  return contextMenuSyncPromise;
}

async function ensureHeartbeatAlarm() {
  try {
    const existing = await browser.alarms.get(HEARTBEAT_ALARM);
    if (
      existing &&
      existing.periodInMinutes === HEARTBEAT_ALARM_INTERVAL_MINUTES
    ) {
      return;
    }
    await browser.alarms.create(HEARTBEAT_ALARM, {
      periodInMinutes: HEARTBEAT_ALARM_INTERVAL_MINUTES,
    });
  } catch (error) {
    console.warn('Failed to ensure heartbeat alarm', error);
  }
}

/**
 * Lightweight Service Worker wakeup hydration.
 * Never rebuilds context menus or runs blocking port scans.
 */
async function hydrateServiceWorker() {
  const startedAt = Date.now();
  await incrementPersistentWakeCount();

  const settings = await getExtensionSettings();
  const connected = settings.isConnected;
  const disabled = settings.shouldDisableExtension;
  const automaticHandoff = settings.enableAutomaticHandoff;

  lastPersistedConnectionStatus = connected;
  lastPersistedPopupLocale = settings.popupLocale;

  await syncHeaderCaptureListener({
    disabled,
    automaticHandoff,
    connected,
  });
  await ensureHeartbeatAlarm();

  lastHydrateDurationMs = Date.now() - startedAt;
  recordLog(
    'info',
    'sw',
    `Hydrated service worker (wake #${swWakeCount}, connected=${connected})`,
    lastHydrateDurationMs,
  );
}

function scheduleHydrate() {
  if (hydratePromise) {
    return hydratePromise;
  }

  hydratePromise = hydrateServiceWorker().finally(() => {
    hydratePromise = null;
  });

  return hydratePromise;
}

/**
 * Full initialization run only on extension install/update or browser startup.
 */
async function initializeExtension() {
  const startedAt = Date.now();
  const state = await browser.storage.local.get(STORAGE_DEFAULTS);
  const pendingDefaults: Record<string, boolean | string | number> = {};

  for (const [key, value] of Object.entries(STORAGE_DEFAULTS)) {
    if (typeof state[key] !== typeof value) {
      pendingDefaults[key] = value;
    }
  }

  if (Object.keys(pendingDefaults).length > 0) {
    await browser.storage.local.set(pendingDefaults);
  }

  settingsVersion++;
  cachedSettings = normalizeExtensionSettings({
    ...state,
    ...pendingDefaults,
  });

  lastPersistedConnectionStatus = cachedSettings.isConnected;
  lastPersistedPopupLocale = cachedSettings.popupLocale;

  await scheduleContextMenuSync();
  await ensureHeartbeatAlarm();
  await syncConnectionBadge();

  if (cachedSettings.shouldDisableExtension) {
    await syncHeaderCaptureListener({ disabled: true });
    recordLog(
      'info',
      'sw',
      'Extension initialized in disabled mode',
      Date.now() - startedAt,
    );
    return;
  }

  const connected = await checkConnection({
    force: true,
    sendHeartbeat: true,
    portScan: 'nearby',
  });
  recordLog(
    'info',
    'sw',
    `Extension initialized (connected=${connected})`,
    Date.now() - startedAt,
  );
}

function scheduleInitialize() {
  if (initializePromise) {
    return initializePromise;
  }

  initializePromise = initializeExtension().finally(() => {
    initializePromise = null;
  });

  return initializePromise;
}

export default defineBackground(() => {
  browser.contextMenus.onClicked.addListener((info, tab) => {
    void handleContextMenuAction(
      info as Record<string, any>,
      tab as Record<string, any>,
    );
  });

  browser.alarms.onAlarm.addListener((alarm) => {
    if (alarm.name !== HEARTBEAT_ALARM) {
      return;
    }

    void (async () => {
      if (await getDisableState()) {
        await syncHeaderCaptureListener({ disabled: true });
        return;
      }
      const startedAt = Date.now();
      const connected = await checkConnection({
        force: true,
        sendHeartbeat: true,
        portScan: 'primary',
      });
      recordLog(
        'info',
        'alarm',
        `Heartbeat alarm tick (connected=${connected})`,
        Date.now() - startedAt,
      );
    })();
  });

  if (supportsDownloadDeterminingFilename()) {
    browser.downloads.onDeterminingFilename.addListener(
      (downloadItem, suggest) => {
        suggest();
        void handoffAutomaticDownload(downloadItem as Record<string, any>);
      },
    );
  } else {
    browser.downloads.onCreated.addListener((downloadItem) => {
      void handoffAutomaticDownload(downloadItem as Record<string, any>, {
        eraseFromHistory: true,
      });
    });
  }

  browser.runtime.onInstalled.addListener(() => {
    void scheduleInitialize();
  });

  browser.runtime.onStartup.addListener(() => {
    void scheduleInitialize();
  });

  browser.runtime.onMessage.addListener((message: unknown) => {
    if (!message || typeof message !== 'object') {
      return false;
    }

    const action = (message as { action?: string }).action;
    if (action === 'checkConnection') {
      const payload = message as {
        force?: boolean;
        portScan?: PortScanMode;
      };
      return getConnectionSnapshot({
        force: payload.force === true,
        portScan: payload.portScan,
      });
    }
    if (action === 'getDiagnostics') {
      return getDiagnosticsSnapshot();
    }
    if (action === 'syncDiagnostics') {
      return (async () => {
        const synced = await pushTelemetryToDesktop(true);
        const snapshot = await getDiagnosticsSnapshot();
        return { synced, ...snapshot };
      })();
    }
    if (action === 'clearLogs') {
      recentLogs.length = 0;
      lastPushedLogId = nextLogId - 1;
      return Promise.resolve({ success: true });
    }

    return false;
  });

  browser.storage.onChanged.addListener((changes, areaName) => {
    if (areaName !== 'local') {
      return;
    }

    if ('bridgePairKey' in changes) {
      pairKeyPromise = undefined;
      lastConnectionCheck = null;
      void checkConnection({ force: true, portScan: 'primary' });
    }
    applySettingsChanges(changes);

    if (STORAGE_KEYS.enableContextMenus in changes) {
      void scheduleContextMenuSync();
    }

    if (
      STORAGE_KEYS.desktopServicePort in changes ||
      STORAGE_KEYS.portMode in changes
    ) {
      lastConnectionCheck = null;
      void checkConnection({ force: true, portScan: 'primary' });
    }

    if (
      STORAGE_KEYS.shouldDisableExtension in changes ||
      STORAGE_KEYS.enableAutomaticHandoff in changes ||
      STORAGE_KEYS.isConnected in changes
    ) {
      void syncHeaderCaptureListener();
    }

    if (
      STORAGE_KEYS.showConnectionBadge in changes ||
      STORAGE_KEYS.isConnected in changes
    ) {
      void syncConnectionBadge();
    }
  });

  // Lightweight hydration only on SW wakeup; full init runs on onInstalled/onStartup.
  void scheduleHydrate();
});
