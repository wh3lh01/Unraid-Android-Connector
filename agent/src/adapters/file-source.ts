import { open, readdir, readFile } from 'node:fs/promises';
import { join } from 'node:path';

/** Reads server files by absolute Unix path; the only seam to the filesystem. */
export interface FileSource {
  readText(path: string): Promise<string>;
  /** The names in a directory, in no particular order. */
  listDir(path: string): Promise<string[]>;
  /** A file's bytes; one larger than `maxBytes` is refused unread. */
  readBytes(path: string, maxBytes: number): Promise<Buffer>;
}

/** The file was read but does not have the expected shape. */
export class InvalidSourceError extends Error {}

/** The file is larger than the caller allows. */
export class FileTooLargeError extends Error {}

export function createFileSource(rootDir: string): FileSource {
  return {
    readText: (path) => readFile(join(rootDir, path), 'utf8'),
    listDir: (path) => readdir(join(rootDir, path)),
    async readBytes(path, maxBytes) {
      const handle = await open(join(rootDir, path), 'r');
      try {
        if ((await handle.stat()).size > maxBytes) throw new FileTooLargeError(path);
        return await handle.readFile();
      } finally {
        await handle.close();
      }
    },
  };
}
