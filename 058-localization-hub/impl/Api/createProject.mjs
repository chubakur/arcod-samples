// Any authenticated user can open a localization project. The owner is the
// only one who imports, approves and publishes; translators join by project id.
// The glossary is stored as "source=target" pairs and checked per message.
export async function createProject(input, io) {
  const actor = await io.actor();
  const name = String(input.name || '').trim();
  const ownerEmail = String(input.ownerEmail || '').trim();
  const sourceLocale = String(input.sourceLocale || '').trim().toLowerCase();
  const targetLocale = String(input.targetLocale || '').trim().toLowerCase();
  const rawGlossary = Array.isArray(input.glossary) ? input.glossary : [];
  const glossary = rawGlossary
    .map((pair) => String(pair || '').trim())
    .filter((pair) => pair.includes('=') && pair.length <= 120);

  if (!name || name.length > 120) return { error: 'Invalid' };
  if (!ownerEmail || !ownerEmail.includes('@') || ownerEmail.length > 160) return { error: 'Invalid' };
  if (!/^[a-z]{2}(-[a-z]{2})?$/.test(sourceLocale)) return { error: 'Invalid' };
  if (!/^[a-z]{2}(-[a-z]{2})?$/.test(targetLocale)) return { error: 'Invalid' };
  if (sourceLocale === targetLocale) return { error: 'Invalid' };
  if (glossary.length > 50) return { error: 'Invalid' };

  const now = new Date().toISOString();
  const project = {
    id: await io.new(),
    ownerId: actor.id,
    name,
    ownerEmail,
    sourceLocale,
    targetLocale,
    glossary,
    createdAt: now,
  };
  // A "status:" literal in a row is read as an HTTP outcome name (#70), so the
  // domain status is assigned after the record literal is built.
  project.status = 'active';
  await io.insert('Project', project);
  await io.insert('Member', {
    id: await io.new(),
    projectId: project.id,
    userId: actor.id,
    role: 'owner',
    createdAt: now,
  });
  return { result: project };
}
