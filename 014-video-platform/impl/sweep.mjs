import { runSweep } from './lib/sweep.mjs';

export async function sweep(input, io) {
  return { result: await runSweep(io) };
}
