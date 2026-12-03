import { STATUS_CODES } from 'node:http';
import type { FastifyInstance } from 'fastify';
import { Type } from 'typebox';

export class HttpError extends Error {
  readonly statusCode: number;

  constructor(statusCode: number, message: string) {
    super(message);
    this.statusCode = statusCode;
  }
}

const ErrorBody = Type.Object({
  statusCode: Type.Integer(),
  error: Type.String(),
  message: Type.String(),
});

/** Responses every authenticated route can give. */
export const ERROR_RESPONSES = {
  401: { description: 'Missing, invalid or revoked credentials', ...ErrorBody },
  403: { description: 'The device role does not allow this', ...ErrorBody },
  429: { description: 'Too many requests', ...ErrorBody },
};

/** Internal errors are logged here and never described to the client. */
export function handleErrors(app: FastifyInstance): void {
  app.setErrorHandler((error: { statusCode?: number; message: string }, _request, reply) => {
    const statusCode = error.statusCode ?? 500;
    if (statusCode >= 500) console.error(error);
    const name = STATUS_CODES[statusCode] ?? 'Error';
    return reply
      .code(statusCode)
      .send({ statusCode, error: name, message: statusCode >= 500 ? name : error.message });
  });
}
