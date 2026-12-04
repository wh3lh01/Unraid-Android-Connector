import type { FastifyInstance } from 'fastify';
import { Type } from 'typebox';

import type { FileSource } from '../adapters/file-source.ts';
import { notificationDir, type NotificationReader } from '../adapters/notifications.ts';
import { ERROR_RESPONSES } from '../core/http.ts';

const Notification = Type.Object({
  id: Type.String(),
  timestamp: Type.Union([Type.String(), Type.Null()]),
  event: Type.String(),
  subject: Type.String(),
  description: Type.String(),
  message: Type.Union([Type.String(), Type.Null()]),
  importance: Type.Enum(['normal', 'warning', 'alert', 'unknown'], { type: 'string' }),
  link: Type.Union([Type.String(), Type.Null()]),
});

export const Notifications = Type.Object({
  /** Newest first, at most a hundred of each. */
  unread: Type.Array(Notification),
  archived: Type.Array(Notification),
});

/** Available when Unraid's notification folder can be listed. */
export async function probeNotifications(source: FileSource): Promise<void> {
  await source.listDir(await notificationDir(source));
}

export function registerNotifications(app: FastifyInstance, reader: NotificationReader): void {
  app.get(
    '/v1/notifications',
    {
      schema: {
        operationId: 'getNotifications',
        summary: "Unraid's notifications and alerts, unread and archived; read only",
        security: [{ device: [] }],
        response: {
          200: { description: 'Notifications', ...Notifications },
          ...ERROR_RESPONSES,
        },
      },
    },
    () => reader.read(),
  );
}
