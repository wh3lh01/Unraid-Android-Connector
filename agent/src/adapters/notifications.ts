import type { FileSource } from './file-source.ts';
import { parseIni } from './ini.ts';

/**
 * Unraid's notifications: one `.notify` file each, unread until dismissed in
 * the WebUI, which moves it to the archive. Only read here, never moved.
 */
export interface Notification {
  /** The file name, unique within its folder. */
  readonly id: string;
  readonly timestamp: string | null;
  readonly event: string;
  readonly subject: string;
  readonly description: string;
  readonly message: string | null;
  readonly importance: 'normal' | 'warning' | 'alert' | 'unknown';
  /** A WebUI path such as `/Main`, never a full address. */
  readonly link: string | null;
}

export interface Notifications {
  readonly unread: readonly Notification[];
  readonly archived: readonly Notification[];
}

const DYNAMIX_CFG = '/boot/config/plugins/dynamix/dynamix.cfg';
const DEFAULT_DIR = '/tmp/notifications';
const NOTIFY_FILE = /^[\w.@+-]{1,200}\.notify$/;
const MAX_FILE_BYTES = 64 * 1024;
const MAX_TEXT = 2000;
/** The newest of each; the WebUI keeps thousands in the archive. */
export const MAX_NOTIFICATIONS = 100;

/** Where Unraid keeps them; settable in Settings → Notifications. */
export async function notificationDir(source: FileSource): Promise<string> {
  try {
    const path = parseIni(await source.readText(DYNAMIX_CFG)).get('notify')?.get('path');
    if (path && /^\/[\w./-]+$/.test(path) && !path.split('/').includes('..')) {
      return path.replace(/\/+$/, '');
    }
  } catch {
    // No settings file: the default.
  }
  return DEFAULT_DIR;
}

/** The WebUI stores HTML fragments; the app shows plain text. */
function plain(value: string | undefined): string {
  return (value ?? '')
    .replace(/<br\s*\/?>/gi, '\n')
    .replace(/<[^>]*>/g, '')
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#0?39;/g, "'")
    .trim()
    .slice(0, MAX_TEXT);
}

export function parseNotification(id: string, text: string): Notification {
  const values = parseIni(text).get('');
  const seconds = values?.get('timestamp');
  const importance = values?.get('importance');
  const link = values?.get('link');
  const message = plain(values?.get('message'));
  return {
    id,
    timestamp: seconds && /^\d+$/.test(seconds) ? new Date(Number(seconds) * 1000).toISOString() : null,
    event: plain(values?.get('event')),
    subject: plain(values?.get('subject')),
    description: plain(values?.get('description')),
    message: message || null,
    importance:
      importance === 'normal' || importance === 'warning' || importance === 'alert'
        ? importance
        : 'unknown',
    link: link && /^\/[\w/?=&.-]*$/.test(link) ? link : null,
  };
}

/**
 * Reads the notifications, keeping the parsed files: a notification is
 * written once and never changed, so only new names are read.
 */
export function createNotificationReader(source: FileSource) {
  const parsed = new Map<string, Notification>();

  async function folder(dir: string): Promise<Notification[]> {
    let names: string[];
    try {
      names = (await source.listDir(dir)).filter((name) => NOTIFY_FILE.test(name));
    } catch (error) {
      // Not there until Unraid sends its first notification.
      if ((error as { code?: unknown }).code === 'ENOENT') return [];
      throw error;
    }
    // Names end in the time the notification was sent, so the newest can be
    // picked before reading any: an archive may hold thousands.
    const sent = (name: string) => Number(/(\d+)\.notify$/.exec(name)?.[1] ?? 0);
    const newest = names.sort((a, b) => sent(b) - sent(a)).slice(0, MAX_NOTIFICATIONS);
    const read = await Promise.all(
      newest.map(async (name) => {
        const path = `${dir}/${name}`;
        const known = parsed.get(path);
        if (known) return known;
        try {
          const bytes = await source.readBytes(path, MAX_FILE_BYTES);
          const notification = parseNotification(name, bytes.toString('utf8'));
          parsed.set(path, notification);
          return notification;
        } catch {
          return null; // dismissed meanwhile, or too large to be one
        }
      }),
    );
    const present = new Set(newest.map((name) => `${dir}/${name}`));
    for (const path of parsed.keys()) {
      if (path.startsWith(`${dir}/`) && !present.has(path)) parsed.delete(path);
    }
    return read
      .filter((notification): notification is Notification => notification !== null)
      .sort((a, b) => (b.timestamp ?? '').localeCompare(a.timestamp ?? '') || b.id.localeCompare(a.id))
      .slice(0, MAX_NOTIFICATIONS);
  }

  return {
    async read(): Promise<Notifications> {
      const dir = await notificationDir(source);
      const [unread, archived] = await Promise.all([
        folder(`${dir}/unread`),
        folder(`${dir}/archive`),
      ]);
      return { unread, archived };
    },
  };
}

export type NotificationReader = ReturnType<typeof createNotificationReader>;
