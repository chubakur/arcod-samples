// The schedule is sealed before the first subject exists: one balanced block
// (each arm forward, then back) repeated twice per site. A site never reads it.
export async function createTrial(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const title = String(input.title || '').trim();
  const protocol = String(input.protocol || '').trim();
  const arms = Array.isArray(input.arms) ? input.arms.map(String) : [];
  const sites = Array.isArray(input.sites) ? input.sites.map(String) : [];
  const blockSize = Number(input.blockSize || 0);
  const dsmbEmail = String(input.dsmbEmail || '').trim();
  if (!title || !protocol || !dsmbEmail) return { error: 'Invalid' };
  if (arms.length < 2 || arms.length > 4 || new Set(arms).size !== arms.length) return { error: 'Invalid' };
  if (sites.length < 1) return { error: 'Invalid' };
  if (blockSize < arms.length || blockSize % arms.length !== 0) return { error: 'Invalid' };

  const id = await io.new();
  const now = new Date().toISOString();
  const block = arms.concat(arms.slice().reverse());
  const slots = [];
  for (let round = 0; round < 2; round += 1) {
    for (let i = 0; i < blockSize; i += 1) slots.push(block[i % block.length]);
  }
  for (const site of sites) {
    const key = 'schedules/' + id + '/' + site + '.json';
    await io.blobPut(key, JSON.stringify({ trialId: id, site, arms: slots }), 'application/json');
  }
  await io.insert('Trial', {
    id,
    title,
    protocol,
    arms,
    sites,
    blockSize,
    sponsorId: String(actor.id),
    sponsorEmail: String(actor.email || 'sponsor@example.com'),
    dsmbEmail,
    status: 'open',
    createdAt: now,
  });
  return { result: { id, title, protocol, arms, sites, blockSize, status: 'open', createdAt: now } };
}
