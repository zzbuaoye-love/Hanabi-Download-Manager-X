import { browser } from 'wxt/browser';
import { EXTENSION_DISPLAY_NAME } from '@/lib/extension-meta';

export type PopupLocale = 'en' | 'zh';

export type PopupMessages = {
  back: string;
  navOverview: string;
  navMonitor: string;
  navSettings: string;
  desktopLink: string;
  desktopReachable: string;
  desktopOffline: string;
  connected: string;
  disconnected: string;
  browser: string;
  mode: string;
  observedRelayMenu: string;
  automaticIntercept: string;
  port: string;
  version: string;
  extensionState: string;
  extensionStateHint: string;
  settings: string;
  sectionGeneral: string;
  sectionAppearance: string;
  sectionConnection: string;
  sectionRuntime: string;
  sectionLogs: string;
  colorSchemeLabel: string;
  colorSchemeSystem: string;
  colorSchemeDark: string;
  colorSchemeLight: string;
  automaticHandoff: string;
  automaticHandoffHint: string;
  contextMenus: string;
  contextMenusHint: string;
  notifications: string;
  notificationsHint: string;
  connectionBadge: string;
  connectionBadgeHint: string;
  enabled: string;
  disabled: string;
  openSettings: string;
  openMonitor: string;
  refresh: string;
  checking: string;
  footerFirefox: string;
  footerChromium: string;
  title: string;
  manualPort: string;
  manualPortHint: string;
  portModeLabel: string;
  portModeAuto: string;
  portModeManual: string;
  portModeAutoHint: string;
  portModeManualHint: string;
  monitorHealthLabel: string;
  monitorHealthy: string;
  monitorWarning: string;
  monitorDegraded: string;
  monitorSwWakes: string;
  monitorLatency: string;
  monitorWebRequest: string;
  monitorWebRequestActive: string;
  monitorWebRequestIdle: string;
  monitorHeaderCache: string;
  monitorHandoffs: string;
  monitorPortProbes: string;
  monitorSyncButton: string;
  monitorSynced: string;
  monitorClearLogs: string;
  monitorNoLogs: string;
};

const MESSAGES: Record<PopupLocale, PopupMessages> = {
  en: {
    back: 'Back',
    navOverview: 'Overview',
    navMonitor: 'Monitor',
    navSettings: 'Settings',
    desktopLink: 'Desktop Link',
    desktopReachable: 'Hanabi desktop service is reachable',
    desktopOffline: 'Desktop service is offline',
    connected: 'Connected',
    disconnected: 'Disconnected',
    browser: 'Browser',
    mode: 'Mode',
    observedRelayMenu: 'Auto',
    automaticIntercept: 'Automatic intercept',
    port: 'Port',
    version: 'Version',
    extensionState: 'Extension Bridge',
    extensionStateHint:
      'Keep the bridge enabled so Hanabi can intercept or relay browser downloads.',
    settings: 'Settings',
    sectionGeneral: 'Download & Behavior',
    sectionAppearance: 'Appearance',
    sectionConnection: 'Desktop Connection',
    sectionRuntime: 'Runtime Telemetry',
    sectionLogs: 'Recent Activity Logs',
    colorSchemeLabel: 'Color Theme',
    colorSchemeSystem: 'System',
    colorSchemeDark: 'Dark',
    colorSchemeLight: 'Light',
    automaticHandoff: 'Automatic takeover',
    automaticHandoffHint:
      'Automatically hand off supported downloads to Hanabi.',
    contextMenus: 'Context menus',
    contextMenusHint: 'Show right-click send-to-Hanabi entries on links and media.',
    notifications: 'Desktop notifications',
    notificationsHint: 'Notify on download relay errors or status changes.',
    connectionBadge: 'Toolbar badge',
    connectionBadgeHint: 'Show desktop connection status on the extension icon.',
    enabled: 'On',
    disabled: 'Off',
    openSettings: 'Settings',
    openMonitor: 'Performance & Logs',
    refresh: 'Refresh',
    checking: 'Checking...',
    footerFirefox:
      'Firefox relays observed downloads and supports on-demand context actions.',
    footerChromium:
      'Chromium intercepts downloads with zero idle background webRequest overhead.',
    title: EXTENSION_DISPLAY_NAME,
    manualPort: 'Desktop Service Port',
    manualPortHint: 'Auto mode probes port 9701 first and scans nearby ports only when needed.',
    portModeLabel: 'Port Mode',
    portModeAuto: 'Auto',
    portModeManual: 'Manual',
    portModeAutoHint: 'Automatically discover the local Hanabi desktop bridge port.',
    portModeManualHint: 'Connect strictly to the port specified below.',
    monitorHealthLabel: 'Extension Health',
    monitorHealthy: 'Healthy',
    monitorWarning: 'Elevated Load',
    monitorDegraded: 'Needs Attention',
    monitorSwWakes: 'SW Wakes',
    monitorLatency: 'Bridge Latency',
    monitorWebRequest: 'webRequest Hook',
    monitorWebRequestActive: 'Active',
    monitorWebRequestIdle: 'Idle (0 IPC)',
    monitorHeaderCache: 'Header Cache',
    monitorHandoffs: 'Handoffs',
    monitorPortProbes: 'Port Probes',
    monitorSyncButton: 'Sync to App',
    monitorSynced: 'Synced',
    monitorClearLogs: 'Clear',
    monitorNoLogs: 'No extension events recorded yet.',
  },
  zh: {
    back: '返回',
    navOverview: '概览',
    navMonitor: '监控',
    navSettings: '设置',
    desktopLink: '桌面端连接',
    desktopReachable: 'Hanabi 桌面服务已连接',
    desktopOffline: '桌面服务未连接',
    connected: '已连接',
    disconnected: '未连接',
    browser: '浏览器',
    mode: '接管模式',
    observedRelayMenu: '自动转发',
    automaticIntercept: '自动拦截',
    port: '桥接端口',
    version: '扩展版本',
    extensionState: '扩展桥接总开关',
    extensionStateHint: '启用后可自动接管或通过右键转发浏览器下载任务。',
    settings: '扩展设置',
    sectionGeneral: '下载与行为',
    sectionAppearance: '外观',
    sectionConnection: '桌面端连接',
    sectionRuntime: '运行性能指标',
    sectionLogs: '扩展实时日志',
    colorSchemeLabel: '深浅主题',
    colorSchemeSystem: '跟随系统',
    colorSchemeDark: '深色',
    colorSchemeLight: '浅色',
    automaticHandoff: '自动接管下载',
    automaticHandoffHint: '自动将支持的浏览器下载交给 Hanabi 桌面端处理。',
    contextMenus: '右键菜单入口',
    contextMenusHint: '在链接、媒体和页面右键菜单中显示发送到 Hanabi。',
    notifications: '状态通知',
    notificationsHint: '接管失败或连接异常时显示浏览器通知。',
    connectionBadge: '工具栏状态角标',
    connectionBadgeHint: '在扩展图标上显示当前桌面端连接状态。',
    enabled: '已开启',
    disabled: '已关闭',
    openSettings: '扩展设置',
    openMonitor: '性能监视与日志',
    refresh: '刷新状态',
    checking: '检测中',
    footerFirefox: 'Firefox 通过下载观测与按需右键动作安全转发任务。',
    footerChromium: 'Chromium 后台休眠零 webRequest 唤醒，下载时按需接管。',
    title: EXTENSION_DISPLAY_NAME,
    manualPort: '桌面端服务端口',
    manualPortHint: '自动模式优先直连 9701，仅必要时并行探测临近端口。',
    portModeLabel: '端口发现模式',
    portModeAuto: '自动',
    portModeManual: '手动',
    portModeAutoHint: '自动发现运行中的本地 Hanabi 桌面服务端口。',
    portModeManualHint: '仅连接下方手动指定的固定端口。',
    monitorHealthLabel: '扩展运行健康度',
    monitorHealthy: '健康流畅',
    monitorWarning: '负载偏高',
    monitorDegraded: '存在异常',
    monitorSwWakes: 'SW 唤醒',
    monitorLatency: '桥接延迟',
    monitorWebRequest: '请求钩子',
    monitorWebRequestActive: '按需挂载',
    monitorWebRequestIdle: '已休眠',
    monitorHeaderCache: '请求头缓存',
    monitorHandoffs: '任务接管',
    monitorPortProbes: '端口探测',
    monitorSyncButton: '同步到桌面端',
    monitorSynced: '已同步',
    monitorClearLogs: '清空',
    monitorNoLogs: '暂无扩展运行日志。',
  },
};

export function normalizePopupLocale(value: string | undefined | null): PopupLocale {
  const normalized = String(value ?? '')
    .trim()
    .toLowerCase()
    .replaceAll('_', '-');

  return normalized.startsWith('zh') ? 'zh' : 'en';
}

export function getFallbackPopupLocale(): PopupLocale {
  const browserLocale =
    browser.i18n?.getUILanguage?.() ??
    globalThis.navigator?.language ??
    'en';

  return normalizePopupLocale(browserLocale);
}

export function getPopupMessages(locale: PopupLocale) {
  return MESSAGES[locale];
}
