import { readFile } from 'node:fs/promises';
import { join } from 'node:path';

/** Reads server files by absolute Unix path; the only seam to the filesystem. */
export interface FileSource {
  readText(path: string): Promise<string>;
}

/** The file was read but does not have the expected shape. */
export class InvalidSourceError extends Error {}

export function createFileSource(rootDir: string): FileSource {
  return { readText: (path) => readFile(join(rootDir, path), 'utf8') };
}
