export async function sessions(input, io) {
  const userId = String(input.userId || '');
  if (!userId) return { result: [] };
  const page = await io.find('Session', { where: { userId }, limit: 100 });
  const now = Math.floor(Date.now() / 1000);
  const result = page.items
    .filter((row) => Number(row.expiresAt || 0) > now)
    .map((row) => ({
      id: row.id,
      userId: row.userId,
      tokenId: row.tokenId,
      expiresAt: Number(row.expiresAt || 0),
      ip: row.ip,
      risk: Number(row.risk || 0),
      createdAt: row.createdAt,
    }));
  return { result };
}
