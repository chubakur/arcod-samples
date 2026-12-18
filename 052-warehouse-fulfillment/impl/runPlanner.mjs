import { runPlanner as runPlan } from './lib/planner.mjs';

export async function runPlanner(input, io) {
  const body = input && typeof input === 'object' ? input : {};
  const nowMs = body.now ? Date.parse(String(body.now)) : Date.now();
  if (!Number.isFinite(nowMs)) return { error: 'Invalid' };
  return { result: await runPlan(io, nowMs) };
}
