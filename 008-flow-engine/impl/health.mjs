export async function health(input, io) {
  const workflows = await io.count('WorkflowRec', { where: {} });
  const runs = await io.count('RunRec', { where: {} });
  return { result: { ok: true, workflows: Number(workflows || 0), runs: Number(runs || 0) } };
}
