export type IniSection = ReadonlyMap<string, string>;

/**
 * Parses emhttp state files. Keys before the first header land in section ''.
 * Section names may be quoted (`["disk1"]`); duplicate keys are last-wins.
 */
export function parseIni(text: string): ReadonlyMap<string, IniSection> {
  let current = new Map<string, string>();
  const sections = new Map([['', current]]);

  for (const rawLine of text.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (line === '' || line.startsWith(';') || line.startsWith('#')) continue;

    const header = /^\["?([^"\]]*)"?\]$/.exec(line);
    if (header) {
      const name = header[1] ?? '';
      current = sections.get(name) ?? new Map<string, string>();
      sections.set(name, current);
      continue;
    }

    const separator = line.indexOf('=');
    if (separator < 1) continue;
    const value = line.slice(separator + 1).trim();
    current.set(line.slice(0, separator).trim(), value.replace(/^"(.*)"$/, '$1'));
  }
  return sections;
}
