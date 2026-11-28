import { browser } from 'wxt/browser';
import { getBrowserLabel, isFirefoxBrowser } from '@/lib/browser';
import {
  DEFAULT_DESKTOP_SERVICE_PORT,
  getHanabiDesktopServiceHost,
} from '@/lib/extension-meta';
import {
  getFallbackPopupLocale,
  getPopupMessages,
  normalizePopupLocale,
} from '@/lib/i18n';
import {
  type BrowserDownloadHandlingMode,
  type ColorSchemePreference,
  type PortMode,
  normalizeBrowserDownloadHandlingMode,
  readPopupStorageState,
  STORAGE_KEYS,
} from '@/lib/storage';
import './style.css';

type PopupView = 'overview' | 'monitor' | 'settings';

type TelemetrySnapshot = {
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
  lastPortScanMode: string;
  lastPortScanDurationMs: number;
  totalPortsProbed: number;
  handoffsSucceeded: number;
  handoffsFailed: number;
  handoffsSkippedSmallFile: number;
  contextMenuDownloads: number;
};

type LogEntry = {
  id: number;
  ts: number;
  level: 'info' | 'warn' | 'error';
  category: string;
  message: string;
  durationMs?: number;
};

type PopupState = {
  isConnected: boolean;
  isEnabled: boolean;
  enableAutomaticHandoff: boolean;
  enableContextMenus: boolean;
  showNotifications: boolean;
  showConnectionBadge: boolean;
  desktopServicePort: number;
  portMode: PortMode;
  colorScheme: ColorSchemePreference;
  locale: string;
  browserDownloadHandlingMode: BrowserDownloadHandlingMode;
  browserDownloadSmallFileThreshold: number;
  refreshing: boolean;
  syncingDiagnostics: boolean;
  diagnosticsSynced: boolean;
  telemetry: TelemetrySnapshot | null;
  logs: LogEntry[];
};

type ConnectionCheckResponse = {
  status?: 'connected' | 'disconnected';
  apiPort?: number;
  locale?: string;
  browserDownloadHandlingMode?: string;
  browserDownloadSmallFileThreshold?: number;
  telemetry?: TelemetrySnapshot;
};

type DiagnosticsResponse = {
  synced?: boolean;
  connected?: boolean;
  apiPort?: number;
  telemetry?: TelemetrySnapshot;
  logs?: LogEntry[];
};

type Child = Node | string | null | undefined;

const rootCandidate = document.getElementById('root');
if (!(rootCandidate instanceof HTMLElement)) {
  throw new Error('Popup root element was not found.');
}
const rootElement: HTMLElement = rootCandidate;

const browserLabel = getBrowserLabel();
const firefox = isFirefoxBrowser();
const systemDarkQuery = window.matchMedia('(prefers-color-scheme: dark)');

let view: PopupView = 'overview';
let portInputValue = String(DEFAULT_DESKTOP_SERVICE_PORT);
let state: PopupState = {
  isConnected: false,
  isEnabled: true,
  enableAutomaticHandoff: true,
  enableContextMenus: true,
  showNotifications: true,
  showConnectionBadge: true,
  desktopServicePort: DEFAULT_DESKTOP_SERVICE_PORT,
  portMode: 'auto',
  colorScheme: 'system',
  locale: getFallbackPopupLocale(),
  browserDownloadHandlingMode: 'smart',
  browserDownloadSmallFileThreshold: 8 * 1024 * 1024,
  refreshing: false,
  syncingDiagnostics: false,
  diagnosticsSynced: false,
  telemetry: null,
  logs: [],
};

// Crisp Miuix / HyperOS rounded-stroke SVG icons (24x24 viewBox, 1.9px stroke).
const SVG_NS = 'http://www.w3.org/2000/svg';
const ICON_STROKES: Record<string, string[]> = {
  refresh: [
    'M20 11a8 8 0 0 0-14.3-4.9L4 8',
    'M4 4v4h4',
    'M4 13a8 8 0 0 0 14.3 4.9L20 16',
    'M20 20v-4h-4',
  ],
  home: [
    'M4 10.5 12 4l8 6.5V19a1.5 1.5 0 0 1-1.5 1.5h-13A1.5 1.5 0 0 1 4 19v-8.5Z',
    'M9.5 20.5V14h5v6.5',
  ],
  pulse: [
    'M3 12h4l2.2-6 3.6 12 2.2-6H21',
  ],
  settings: [
    'M12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6Z',
    'M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 1 1-4 0v-.09a1.65 1.65 0 0 0-1-1.51 1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 1 1 0-4h.09a1.65 1.65 0 0 0 1.51-1 1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33h.08a1.65 1.65 0 0 0 1-1.51V3a2 2 0 1 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82v.08a1.65 1.65 0 0 0 1.51 1H21a2 2 0 1 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1Z',
  ],
  cloud: [
    'M7 18h10a4 4 0 0 0 .7-7.94A5.5 5.5 0 0 0 7.1 8.5 4.25 4.25 0 0 0 7 18Z',
  ],
  power: [
    'M12 3v8',
    'M7.05 6.45a7.5 7.5 0 1 0 9.9 0',
  ],
  chevronRight: [
    'm9 6 6 6-6 6',
  ],
  upload: [
    'M12 16V4',
    'm7 9 5-5 5 5',
    'M5 20h14',
  ],
  trash: [
    'M4 7h16',
    'M9 7V4.5A1.5 1.5 0 0 1 10.5 3h3A1.5 1.5 0 0 1 15 4.5V7',
    'M6 7l1 12.5A1.5 1.5 0 0 0 8.5 21h7a1.5 1.5 0 0 0 1.5-1.5L18 7',
  ],
};

function createIcon(name: keyof typeof ICON_STROKES, size = 16, className = '') {
  const svg = document.createElementNS(SVG_NS, 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('width', String(size));
  svg.setAttribute('height', String(size));
  svg.setAttribute('fill', 'none');
  svg.setAttribute('stroke', 'currentColor');
  svg.setAttribute('stroke-width', '1.9');
  svg.setAttribute('stroke-linecap', 'round');
  svg.setAttribute('stroke-linejoin', 'round');
  svg.setAttribute('aria-hidden', 'true');
  if (className) {
    svg.setAttribute('class', className);
  }
  for (const d of ICON_STROKES[name] ?? []) {
    const path = document.createElementNS(SVG_NS, 'path');
    path.setAttribute('d', d);
    svg.appendChild(path);
  }
  return svg;
}

function classNames(...tokens: Array<string | false | null | undefined>) {
  return tokens.filter(Boolean).join(' ');
}

function appendChildren(parent: Node, children: Child[]) {
  for (const child of children) {
    if (child === null || child === undefined) continue;
    parent.appendChild(
      typeof child === 'string' ? document.createTextNode(child) : child,
    );
  }
  return parent;
}

function createEl<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  className?: string,
  children: Child[] = [],
) {
  const el = document.createElement(tag);
  if (className) el.className = className;
  appendChildren(el, children);
  return el;
}

function createText(
  tag: 'p' | 'span' | 'button',
  className: string,
  text: string,
) {
  const el = createEl(tag, className);
  el.textContent = text;
  return el;
}

function createSwitch({
  checked,
  label,
  onChange,
}: {
  checked: boolean;
  label: string;
  onChange: (checked: boolean) => void;
}) {
  const wrapper = createEl('label', 'popup-switch');
  const input = document.createElement('input');
  input.type = 'checkbox';
  input.checked = checked;
  input.className = 'popup-switch__input';
  input.setAttribute('aria-label', label);
  input.addEventListener('change', () => onChange(input.checked));

  const track = createEl('span', 'popup-switch__track', [
    createEl('span', 'popup-switch__thumb'),
  ]);
  track.setAttribute('aria-hidden', 'true');

  wrapper.append(input, track);
  return wrapper;
}

function applyThemeAttributes() {
  const resolvedTheme =
    state.colorScheme === 'system'
      ? systemDarkQuery.matches
        ? 'dark'
        : 'light'
      : state.colorScheme;
  document.documentElement.dataset.theme = resolvedTheme;
}

function getMessages() {
  return getPopupMessages(normalizePopupLocale(state.locale));
}

function formatThreshold(bytes: number) {
  const mb = bytes / 1024 / 1024;
  return `${Number.isInteger(mb) ? mb.toFixed(0) : mb.toFixed(1)} MB`;
}

function formatBytes(bytes: number) {
  if (bytes < 1024) return `${bytes} B`;
  return `${(bytes / 1024).toFixed(1)} KB`;
}

function formatTime(ts: number) {
  const date = new Date(ts);
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}`;
}

function getHandlingModeLabel() {
  const zh = normalizePopupLocale(state.locale) === 'zh';
  switch (state.browserDownloadHandlingMode) {
    case 'always_ask':
      return zh ? '总是询问' : 'Always ask';
    case 'silent_takeover':
      return zh ? '静默接管' : 'Silent';
    case 'small_files_to_browser':
      return zh ? '小文件交浏览器' : 'Small files browser';
    default:
      return zh
        ? `智能 < ${formatThreshold(state.browserDownloadSmallFileThreshold)}`
        : `Smart < ${formatThreshold(state.browserDownloadSmallFileThreshold)}`;
  }
}

function evaluateHealth(
  telemetry: TelemetrySnapshot | null,
): 'healthy' | 'warning' | 'degraded' {
  if (!telemetry) return state.isConnected ? 'healthy' : 'warning';
  if (
    telemetry.lastHealthLatencyMs > 500 ||
    telemetry.headerCacheSize >= telemetry.headerCacheLimit ||
    (telemetry.healthChecksTotal >= 4 &&
      telemetry.healthChecksFailed / telemetry.healthChecksTotal > 0.5)
  ) {
    return 'degraded';
  }
  if (
    telemetry.avgHealthLatencyMs > 200 ||
    telemetry.headerCacheSize > telemetry.headerCacheLimit * 0.75
  ) {
    return 'warning';
  }
  return 'healthy';
}

function setView(nextView: PopupView) {
  view = nextView;
  if (nextView === 'monitor') {
    void loadDiagnostics();
  }
  render();
}

function patchState(patch: Partial<PopupState>) {
  state = { ...state, ...patch };
  applyThemeAttributes();
  render();
}

async function syncState() {
  const values = await readPopupStorageState();
  portInputValue = String(values.desktopServicePort);
  patchState({
    isConnected: values.isConnected,
    isEnabled: !values.shouldDisableExtension,
    enableAutomaticHandoff: values.enableAutomaticHandoff,
    enableContextMenus: values.enableContextMenus,
    showNotifications: values.showNotifications,
    showConnectionBadge: values.showConnectionBadge,
    desktopServicePort: values.desktopServicePort,
    portMode: values.portMode,
    colorScheme: values.colorScheme,
    locale: values.popupLocale,
  });
}

async function refreshConnection(options: { force?: boolean } = {}) {
  const force = options.force === true;
  patchState({ refreshing: true });
  let nextPatch: Partial<PopupState> = { refreshing: false };
  try {
    const response = (await browser.runtime.sendMessage({
      action: 'checkConnection',
      force,
      portScan: force ? 'full' : 'primary',
    })) as ConnectionCheckResponse | undefined;

    if (response) {
      nextPatch = {
        refreshing: false,
        isConnected: response.status === 'connected',
        desktopServicePort:
          typeof response.apiPort === 'number'
            ? response.apiPort
            : state.desktopServicePort,
        locale: response.locale ?? state.locale,
        browserDownloadHandlingMode: normalizeBrowserDownloadHandlingMode(
          response.browserDownloadHandlingMode,
        ),
        browserDownloadSmallFileThreshold:
          typeof response.browserDownloadSmallFileThreshold === 'number'
            ? response.browserDownloadSmallFileThreshold
            : state.browserDownloadSmallFileThreshold,
        telemetry: response.telemetry ?? state.telemetry,
      };
    }
  } finally {
    patchState(nextPatch);
  }
}

async function loadDiagnostics() {
  try {
    const response = (await browser.runtime.sendMessage({
      action: 'getDiagnostics',
    })) as DiagnosticsResponse | undefined;
    if (response) {
      patchState({
        telemetry: response.telemetry ?? state.telemetry,
        logs: Array.isArray(response.logs) ? response.logs : state.logs,
      });
    }
  } catch {
    // Ignore transient SW message errors.
  }
}

async function syncDiagnosticsToDesktop() {
  patchState({ syncingDiagnostics: true, diagnosticsSynced: false });
  try {
    const response = (await browser.runtime.sendMessage({
      action: 'syncDiagnostics',
    })) as DiagnosticsResponse | undefined;
    patchState({
      syncingDiagnostics: false,
      diagnosticsSynced: response?.synced === true,
      telemetry: response?.telemetry ?? state.telemetry,
      logs: Array.isArray(response?.logs) ? response.logs : state.logs,
    });
  } catch {
    patchState({ syncingDiagnostics: false, diagnosticsSynced: false });
  }
}

async function clearExtensionLogs() {
  await browser.runtime.sendMessage({ action: 'clearLogs' });
  patchState({ logs: [] });
}

async function writeStorage(key: string, value: unknown) {
  await browser.storage.local.set({ [key]: value });
}

async function commitManualPort(nextValue = portInputValue) {
  const parsedValue = Number(nextValue);
  if (
    Number.isInteger(parsedValue) &&
    parsedValue >= 1024 &&
    parsedValue <= 65535
  ) {
    await writeStorage(STORAGE_KEYS.desktopServicePort, parsedValue);
    return;
  }
  portInputValue = String(state.desktopServicePort);
  render();
}

function renderTopBar() {
  const t = getMessages();
  const items: Array<{
    id: PopupView;
    label: string;
    icon: keyof typeof ICON_STROKES;
  }> = [
    { id: 'overview', label: t.navOverview, icon: 'home' },
    { id: 'monitor', label: t.navMonitor, icon: 'pulse' },
    { id: 'settings', label: t.navSettings, icon: 'settings' },
  ];

  const nav = createEl(
    'nav',
    'popup-nav',
    items.map((item) => {
      const btn = createEl(
        'button',
        classNames('popup-nav__item', view === item.id && 'is-active'),
        [createIcon(item.icon, 15), item.label],
      );
      btn.type = 'button';
      btn.addEventListener('click', () => setView(item.id));
      return btn;
    }),
  );

  const refreshBtn = createEl('button', 'topbar-icon-btn', [
    createIcon('refresh', 18, state.refreshing ? 'spin' : ''),
  ]);
  refreshBtn.type = 'button';
  refreshBtn.disabled = state.refreshing;
  refreshBtn.title = t.refresh;
  refreshBtn.setAttribute('aria-label', t.refresh);
  refreshBtn.addEventListener('click', () => {
    void refreshConnection({ force: true }).then(() => {
      if (view === 'monitor') {
        void loadDiagnostics();
      }
    });
  });

  return createEl('header', 'popup-topbar', [nav, refreshBtn]);
}

function renderOverviewView() {
  const t = getMessages();
  const frag = document.createDocumentFragment();

  const statusPill = createEl(
    'span',
    classNames(
      'status-pill',
      state.isConnected ? 'status-pill--success' : 'status-pill--error',
    ),
    [
      createEl('span', 'status-pill__dot'),
      state.isConnected ? t.connected : t.disconnected,
    ],
  );

  const connectionCard = createEl('section', 'popup-card', [
    createEl('div', 'popup-row', [
      createEl('div', 'popup-row__lead', [
        createEl(
          'span',
          classNames(
            'popup-icon-badge',
            state.isConnected
              ? 'popup-icon-badge--success'
              : 'popup-icon-badge--error',
          ),
          [createIcon('cloud', 18)],
        ),
        createEl('div', 'popup-copy', [
          createText('p', 'popup-row-title', t.desktopLink),
          createText(
            'p',
            'popup-row-desc',
            state.isConnected ? t.desktopReachable : t.desktopOffline,
          ),
        ]),
      ]),
      statusPill,
    ]),
    createEl('div', 'popup-divider'),
    createEl('div', 'popup-row', [
      createEl('div', 'popup-row__lead', [
        createEl('span', 'popup-icon-badge popup-icon-badge--accent', [
          createIcon('power', 17),
        ]),
        createEl('div', 'popup-copy', [
          createText('p', 'popup-row-title', t.extensionState),
          createText('p', 'popup-row-desc', t.extensionStateHint),
        ]),
      ]),
      createEl('div', 'popup-row__trail', [
        createSwitch({
          checked: state.isEnabled,
          label: t.extensionState,
          onChange: (checked) => {
            patchState({ isEnabled: checked });
            void writeStorage(STORAGE_KEYS.shouldDisableExtension, !checked);
          },
        }),
      ]),
    ]),
  ]);

  frag.appendChild(connectionCard);

  const latencyText =
    state.telemetry && state.telemetry.lastHealthLatencyMs > 0
      ? `${state.telemetry.lastHealthLatencyMs} ms`
      : '--';
  const hookText = state.telemetry?.webRequestAttached
    ? t.monitorWebRequestActive
    : t.monitorWebRequestIdle;

  frag.appendChild(
    createEl('div', 'metric-grid', [
      createEl('div', 'metric-tile', [
        createText('p', 'metric-tile__label', t.mode),
        createText(
          'p',
          'metric-tile__value',
          firefox ? t.observedRelayMenu : getHandlingModeLabel(),
        ),
      ]),
      createEl('div', 'metric-tile', [
        createText('p', 'metric-tile__label', t.port),
        createText(
          'p',
          'metric-tile__value metric-tile__value--mono',
          getHanabiDesktopServiceHost(state.desktopServicePort),
        ),
      ]),
      createEl('div', 'metric-tile', [
        createText('p', 'metric-tile__label', t.monitorLatency),
        createText('p', 'metric-tile__value metric-tile__value--mono', latencyText),
      ]),
      createEl('div', 'metric-tile', [
        createText('p', 'metric-tile__label', t.monitorWebRequest),
        createText('p', 'metric-tile__value', hookText),
      ]),
    ]),
  );

  const monitorRowBtn = createEl('button', 'popup-row popup-row--clickable', [
    createEl('div', 'popup-row__lead', [
      createEl('span', 'popup-icon-badge popup-icon-badge--accent', [
        createIcon('pulse', 17),
      ]),
      createEl('div', 'popup-copy', [
        createText('p', 'popup-row-title', t.openMonitor),
        createText(
          'p',
          'popup-row-desc',
          state.telemetry
            ? `${t.monitorHeaderCache}: ${state.telemetry.headerCacheSize}/${state.telemetry.headerCacheLimit} · ${t.monitorSwWakes}: ${state.telemetry.swWakeCount}`
            : t.sectionRuntime,
        ),
      ]),
    ]),
    createEl('span', 'popup-chevron', [createIcon('chevronRight', 16)]),
  ]);
  monitorRowBtn.type = 'button';
  monitorRowBtn.addEventListener('click', () => setView('monitor'));

  const settingsRowBtn = createEl('button', 'popup-row popup-row--clickable', [
    createEl('div', 'popup-row__lead', [
      createEl('span', 'popup-icon-badge', [createIcon('settings', 17)]),
      createEl('div', 'popup-copy', [
        createText('p', 'popup-row-title', t.openSettings),
        createText(
          'p',
          'popup-row-desc',
          `${browserLabel} · v${browser.runtime.getManifest().version}`,
        ),
      ]),
    ]),
    createEl('span', 'popup-chevron', [createIcon('chevronRight', 16)]),
  ]);
  settingsRowBtn.type = 'button';
  settingsRowBtn.addEventListener('click', () => setView('settings'));

  frag.appendChild(
    createEl('section', 'popup-card', [
      monitorRowBtn,
      createEl('div', 'popup-divider'),
      settingsRowBtn,
    ]),
  );

  frag.appendChild(
    createText(
      'p',
      'popup-footer',
      firefox ? t.footerFirefox : t.footerChromium,
    ),
  );

  return frag;
}

function renderMonitorView() {
  const t = getMessages();
  const frag = document.createDocumentFragment();
  const telemetry = state.telemetry;
  const health = evaluateHealth(telemetry);

  const healthLabel =
    health === 'healthy'
      ? t.monitorHealthy
      : health === 'warning'
        ? t.monitorWarning
        : t.monitorDegraded;
  const healthBadgeClass =
    health === 'healthy'
      ? 'status-pill--success'
      : health === 'warning'
        ? 'status-pill--warning'
        : 'status-pill--error';

  const syncBtn = createEl('button', 'popup-btn popup-btn--primary', [
    createIcon('upload', 15),
    state.diagnosticsSynced ? t.monitorSynced : t.monitorSyncButton,
  ]);
  syncBtn.type = 'button';
  syncBtn.disabled = state.syncingDiagnostics || !state.isConnected;
  syncBtn.addEventListener('click', () => {
    void syncDiagnosticsToDesktop();
  });

  frag.appendChild(
    createEl('section', 'popup-section', [
      createText('p', 'popup-section__title', t.sectionRuntime),
      createEl('div', 'popup-card', [
        createEl('div', 'popup-row', [
          createEl('div', 'popup-row__lead', [
            createEl(
              'span',
              classNames(
                'popup-icon-badge',
                health === 'healthy'
                  ? 'popup-icon-badge--success'
                  : health === 'warning'
                    ? 'popup-icon-badge--warning'
                    : 'popup-icon-badge--error',
              ),
              [createIcon('pulse', 18)],
            ),
            createEl('div', 'popup-copy', [
              createText('p', 'popup-row-title', t.monitorHealthLabel),
              createEl('span', classNames('status-pill', healthBadgeClass), [
                createEl('span', 'status-pill__dot'),
                healthLabel,
              ]),
            ]),
          ]),
          syncBtn,
        ]),
      ]),
    ]),
  );

  frag.appendChild(
    createEl('div', 'metric-grid', [
      createEl('div', 'metric-tile', [
        createText('p', 'metric-tile__label', t.monitorSwWakes),
        createText(
          'p',
          'metric-tile__value metric-tile__value--mono',
          telemetry
            ? `#${telemetry.swWakeCount} (${telemetry.lastHydrateDurationMs}ms)`
            : '--',
        ),
      ]),
      createEl('div', 'metric-tile', [
        createText('p', 'metric-tile__label', t.monitorLatency),
        createText(
          'p',
          'metric-tile__value metric-tile__value--mono',
          telemetry
            ? `${telemetry.lastHealthLatencyMs}ms / avg ${telemetry.avgHealthLatencyMs}ms`
            : '--',
        ),
      ]),
      createEl('div', 'metric-tile', [
        createText('p', 'metric-tile__label', t.monitorWebRequest),
        createText(
          'p',
          'metric-tile__value',
          telemetry
            ? `${telemetry.webRequestAttached ? t.monitorWebRequestActive : t.monitorWebRequestIdle} (${telemetry.webRequestEventsTotal})`
            : '--',
        ),
      ]),
      createEl('div', 'metric-tile', [
        createText('p', 'metric-tile__label', t.monitorHeaderCache),
        createText(
          'p',
          'metric-tile__value metric-tile__value--mono',
          telemetry
            ? `${telemetry.headerCacheSize}/${telemetry.headerCacheLimit} · ${formatBytes(telemetry.headerCacheEstimatedBytes)}`
            : '--',
        ),
      ]),
      createEl('div', 'metric-tile', [
        createText('p', 'metric-tile__label', t.monitorPortProbes),
        createText(
          'p',
          'metric-tile__value metric-tile__value--mono',
          telemetry
            ? `${telemetry.totalPortsProbed} (${telemetry.lastPortScanMode})`
            : '--',
        ),
      ]),
      createEl('div', 'metric-tile', [
        createText('p', 'metric-tile__label', t.monitorHandoffs),
        createText(
          'p',
          'metric-tile__value metric-tile__value--mono',
          telemetry
            ? `${telemetry.handoffsSucceeded} ok / ${telemetry.handoffsFailed} err`
            : '--',
        ),
      ]),
    ]),
  );

  const clearBtn = createEl('button', 'popup-btn popup-btn--compact', [
    createIcon('trash', 14),
    t.monitorClearLogs,
  ]);
  clearBtn.type = 'button';
  clearBtn.disabled = state.logs.length === 0;
  clearBtn.addEventListener('click', () => {
    void clearExtensionLogs();
  });

  const logList = createEl('div', 'log-list');
  if (state.logs.length === 0) {
    logList.appendChild(createText('p', 'log-empty', t.monitorNoLogs));
  } else {
    for (const entry of state.logs.slice(0, 30)) {
      logList.appendChild(
        createEl('div', 'log-item', [
          createEl('div', 'log-item__meta', [
            createText('span', `log-level log-level--${entry.level}`, entry.level),
            createText('span', '', `[${entry.category}]`),
            createText('span', '', formatTime(entry.ts)),
            entry.durationMs !== undefined
              ? createText('span', '', `${entry.durationMs}ms`)
              : null,
          ]),
          createText('p', 'log-item__msg', entry.message),
        ]),
      );
    }
  }

  frag.appendChild(
    createEl('section', 'popup-section', [
      createEl('div', 'popup-section__bar', [
        createText('p', 'popup-section__title', t.sectionLogs),
        clearBtn,
      ]),
      createEl('div', 'popup-card', [logList]),
    ]),
  );

  return frag;
}

function renderSettingsView() {
  const t = getMessages();
  const usesManualPort = state.portMode !== 'auto';
  const frag = document.createDocumentFragment();

  function createSegmentedControl<T extends string>(
    options: Array<{ value: T; label: string }>,
    current: T,
    onSelect: (value: T) => void,
  ) {
    return createEl(
      'div',
      'segmented',
      options.map((opt) => {
        const btn = createEl(
          'button',
          classNames('segmented__btn', current === opt.value && 'is-active'),
          [opt.label],
        );
        btn.type = 'button';
        btn.addEventListener('click', () => onSelect(opt.value));
        return btn;
      }),
    );
  }

  function createSwitchRow(
    title: string,
    desc: string,
    checked: boolean,
    onChange: (next: boolean) => void,
  ) {
    return createEl('div', 'popup-row', [
      createEl('div', 'popup-copy', [
        createText('p', 'popup-row-title', title),
        createText('p', 'popup-row-desc', desc),
      ]),
      createSwitch({ checked, label: title, onChange }),
    ]);
  }

  // Section 1: Appearance (Color Theme only)
  frag.appendChild(
    createEl('section', 'popup-section', [
      createText('p', 'popup-section__title', t.sectionAppearance),
      createEl('div', 'popup-card', [
        createEl('div', 'popup-row popup-row--stacked', [
          createText('p', 'popup-row-title', t.colorSchemeLabel),
          createSegmentedControl<ColorSchemePreference>(
            [
              { value: 'system', label: t.colorSchemeSystem },
              { value: 'dark', label: t.colorSchemeDark },
              { value: 'light', label: t.colorSchemeLight },
            ],
            state.colorScheme,
            (nextScheme) => {
              patchState({ colorScheme: nextScheme });
              void writeStorage(STORAGE_KEYS.colorScheme, nextScheme);
            },
          ),
        ]),
      ]),
    ]),
  );

  // Section 2: Download & Behavior
  frag.appendChild(
    createEl('section', 'popup-section', [
      createText('p', 'popup-section__title', t.sectionGeneral),
      createEl('div', 'popup-card', [
        createSwitchRow(
          t.automaticHandoff,
          t.automaticHandoffHint,
          state.enableAutomaticHandoff,
          (checked) => {
            patchState({ enableAutomaticHandoff: checked });
            void writeStorage(STORAGE_KEYS.enableAutomaticHandoff, checked);
          },
        ),
        createEl('div', 'popup-divider'),
        createSwitchRow(
          t.contextMenus,
          t.contextMenusHint,
          state.enableContextMenus,
          (checked) => {
            patchState({ enableContextMenus: checked });
            void writeStorage(STORAGE_KEYS.enableContextMenus, checked);
          },
        ),
        createEl('div', 'popup-divider'),
        createSwitchRow(
          t.notifications,
          t.notificationsHint,
          state.showNotifications,
          (checked) => {
            patchState({ showNotifications: checked });
            void writeStorage(STORAGE_KEYS.showNotifications, checked);
          },
        ),
        createEl('div', 'popup-divider'),
        createSwitchRow(
          t.connectionBadge,
          t.connectionBadgeHint,
          state.showConnectionBadge,
          (checked) => {
            patchState({ showConnectionBadge: checked });
            void writeStorage(STORAGE_KEYS.showConnectionBadge, checked);
          },
        ),
      ]),
    ]),
  );

  // Section 3: Desktop Connection / Port
  const connectionChildren: Child[] = [
    createEl('div', 'popup-row popup-row--stacked', [
      createEl('div', 'popup-copy', [
        createText('p', 'popup-row-title', t.portModeLabel),
        createText(
          'p',
          'popup-row-desc',
          usesManualPort ? t.portModeManualHint : t.portModeAutoHint,
        ),
      ]),
      createSegmentedControl<'auto' | 'manual'>(
        [
          { value: 'auto', label: t.portModeAuto },
          { value: 'manual', label: t.portModeManual },
        ],
        usesManualPort ? 'manual' : 'auto',
        (mode) => {
          patchState({ portMode: mode });
          void writeStorage(STORAGE_KEYS.portMode, mode);
        },
      ),
    ]),
  ];

  if (usesManualPort) {
    const manualPortInput = document.createElement('input');
    manualPortInput.className = 'popup-input';
    manualPortInput.inputMode = 'numeric';
    manualPortInput.max = '65535';
    manualPortInput.min = '1024';
    manualPortInput.type = 'number';
    manualPortInput.value = portInputValue;
    manualPortInput.setAttribute('aria-label', t.manualPort);
    manualPortInput.addEventListener('blur', () => {
      void commitManualPort();
    });
    manualPortInput.addEventListener('input', () => {
      portInputValue = manualPortInput.value;
    });
    manualPortInput.addEventListener('keydown', (event) => {
      if (event.key === 'Enter') {
        void commitManualPort(manualPortInput.value);
        manualPortInput.blur();
      }
    });

    connectionChildren.push(
      createEl('div', 'popup-divider'),
      createEl('div', 'popup-row popup-row--stacked', [
        createEl('div', 'popup-copy', [
          createText('p', 'popup-row-title', t.manualPort),
          createText('p', 'popup-row-desc', t.manualPortHint),
        ]),
        manualPortInput,
      ]),
    );
  }

  frag.appendChild(
    createEl('section', 'popup-section', [
      createText('p', 'popup-section__title', t.sectionConnection),
      createEl('div', 'popup-card', connectionChildren),
    ]),
  );

  return frag;
}

function render() {
  applyThemeAttributes();
  const root = createEl('div', 'popup-root');
  const shell = createEl('div', 'popup-shell', [
    renderTopBar(),
    view === 'overview'
      ? renderOverviewView()
      : view === 'monitor'
        ? renderMonitorView()
        : renderSettingsView(),
  ]);
  root.appendChild(shell);
  rootElement.replaceChildren(root);
}

function handleStorageChange(changes: Record<string, unknown>, areaName: string) {
  if (areaName !== 'local') return;
  const relevantKeys = [
    STORAGE_KEYS.isConnected,
    STORAGE_KEYS.popupLocale,
    STORAGE_KEYS.shouldDisableExtension,
    STORAGE_KEYS.enableAutomaticHandoff,
    STORAGE_KEYS.enableContextMenus,
    STORAGE_KEYS.showNotifications,
    STORAGE_KEYS.showConnectionBadge,
    STORAGE_KEYS.desktopServicePort,
    STORAGE_KEYS.portMode,
    STORAGE_KEYS.colorScheme,
  ];
  if (relevantKeys.some((key) => key in changes)) {
    void syncState();
  }
}

systemDarkQuery.addEventListener('change', () => {
  if (state.colorScheme === 'system') {
    applyThemeAttributes();
  }
});

render();
browser.storage.onChanged.addListener(handleStorageChange);
void syncState();
void refreshConnection({ force: false });
