// A translator submits target text. The Python quality service owns the rules:
// placeholders must survive and glossary pairs whose source term appears in the
// source must use the agreed target term. A score below 80 goes to a human.
export async function submit(input, io) {
  const actor = await io.actor();
  const projectId = String(input.projectId || '');
  const msgKey = String(input.msgKey || '');
  const text = String(input.text || '').trim();

  if (!projectId || !msgKey) return { error: 'NotFound' };
  if (!text || text.length > 2000) return { error: 'Invalid' };

  const project = await io.fetch('Project', projectId);
  if (!project) return { error: 'NotFound' };
  if (!(await l10nCanSubmit(io, actor, project))) return { error: 'Forbidden' };

  const found = await io.find('Translation', {
    where: { projectId, msgKey },
    limit: 1,
  });
  const row = (found.items || [])[0];
  if (!row) return { error: 'NotFound' };

  const reply = await io.remote('QualityApi', 'analyze', {
    sourceText: row.sourceText,
    translatedText: text,
    glossary: (project.glossary || []).join(','),
    locale: project.targetLocale,
  });
  if (!reply || reply.status !== 200 || !reply.body) {
    throw new Error('quality service answered ' + (reply ? reply.status : 0));
  }
  const body = reply.body;
  const score = Number(body.score || 0);
  const issues = Array.isArray(body.issues) ? body.issues.map(String) : [];
  const status = score >= 80 ? 'auto_ok' : 'needs_review';

  const updated = {
    translatedText: text,
    score,
    issues,
    updatedAt: new Date().toISOString(),
  };
  updated.status = status;
  await io.update('Translation', row.id, updated);
  return { result: Object.assign({}, row, updated) };
}

async function l10nCanSubmit(io, actor, project) {
  if (actor.admin) return true;
  if (project.ownerId === actor.id) return true;
  const found = await io.find('Member', {
    where: { projectId: project.id, userId: actor.id },
    limit: 1,
  });
  return (found.items || []).length > 0;
}
