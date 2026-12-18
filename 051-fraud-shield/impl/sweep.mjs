import { runSweep } from './lib/sweep.mjs';

export async function sweep(input, io) {
  const body = input && typeof input === 'object' ? input : {};
  const now = body.now ? Date.parse(String(body.now)) : Date.now();
  if (!Number.isFinite(now)) return { result: { stale: 0, rescored: 0 } };
  return { result: await runSweep(io, now) };
}
