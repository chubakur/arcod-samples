import { runDispatch } from './lib/dispatch.mjs';

export async function dispatch(input, io) {
  const parsed = input.now ? Date.parse(String(input.now)) : Date.now();
  if (!Number.isFinite(parsed)) return { result: { due: 0, queued: 0 } };
  const out = await runDispatch(io, parsed);
  return { result: out };
}
