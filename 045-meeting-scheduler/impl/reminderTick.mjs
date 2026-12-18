import { runDispatch } from './lib/dispatch.mjs';

export async function reminderTick(input, io) {
  const out = await runDispatch(io, Date.now());
  return { result: out };
}
