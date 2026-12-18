import { runSweep } from './lib/retention.mjs';

export async function sweep(input, io) {
  const horizonHours = Number(input.horizonHours == null ? 24 : input.horizonHours);
  return runSweep(io, horizonHours);
}
