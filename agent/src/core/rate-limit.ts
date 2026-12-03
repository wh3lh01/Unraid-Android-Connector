const WINDOW_MS = 60 * 1000;
const MAX_KEYS = 10_000;

export interface RateLimit {
  isExceeded(key: string): boolean;
  hit(key: string): void;
}

/** Counts per key in fixed one-minute windows. */
export function createRateLimit(max: number, now: () => number = Date.now): RateLimit {
  let hits = new Map<string, number>();
  let windowEnd = 0;

  function roll(): void {
    if (now() < windowEnd && hits.size < MAX_KEYS) return;
    hits = new Map();
    windowEnd = now() + WINDOW_MS;
  }

  return {
    isExceeded(key) {
      roll();
      return (hits.get(key) ?? 0) >= max;
    },
    hit(key) {
      roll();
      hits.set(key, (hits.get(key) ?? 0) + 1);
    },
  };
}
