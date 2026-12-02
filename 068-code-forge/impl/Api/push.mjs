// One commit writes whole files. The commit tree is the parent tree plus the
// written paths: unchanged files are copied object by object, so a manifest is
// a complete tree and the Go diff never has to guess what a commit inherited.
// A new branch starts from the default branch head (main).
const PUSH_NL = String.fromCharCode(10);

export async function push(input, io) {
  const actor = await io.actor();
  const repoId = String(input.repoId || '');
  const branch = String(input.branch || '').trim();
  const message = String(input.message || '').trim();
  const files = Array.isArray(input.files) ? input.files : [];

  if (!branch || !/^[A-Za-z0-9][A-Za-z0-9._\/-]{0,60}$/.test(branch)) return { error: 'Invalid' };
  if (!message || message.length > 200) return { error: 'Invalid' };
  if (!files.length || files.length > 20) return { error: 'Invalid' };

  const repo = await io.fetch('Repo', repoId);
  if (!repo) return { error: 'NotFound' };
  if (repo.ownerId !== actor.id) return { error: 'Forbidden' };

  const seen = new Set();
  const entries = [];
  for (const raw of files) {
    const path = String((raw && raw.path) || '').trim();
    const content = String((raw && raw.content) !== undefined ? raw.content : '');
    if (!path || path.length > 120) return { error: 'Invalid' };
    if (!/^[A-Za-z0-9._\/-]+$/.test(path) || path.indexOf('..') >= 0 || path[0] === '/') return { error: 'Invalid' };
    if (content.length > 60000) return { error: 'Invalid' };
    if (seen.has(path)) return { error: 'Invalid' };
    seen.add(path);
    entries.push({ path, content, lines: content ? content.split(PUSH_NL).length : 0 });
  }

  const onBranch = await io.find('Commit', { where: { repoId, branch }, order: 'createdAt desc', limit: 1 });
  let parent = (onBranch.items || [])[0];
  if (!parent && branch !== 'main') {
    const onMain = await io.find('Commit', { where: { repoId, branch: 'main' }, order: 'createdAt desc', limit: 1 });
    parent = (onMain.items || [])[0];
  }

  const tree = new Map();
  if (parent) {
    const raw = await io.blobGet('commits/' + repoId + '/' + parent.id + '/manifest.json');
    if (raw) {
      try {
        const parsed = JSON.parse(raw);
        for (const item of parsed.files || []) {
          const path = String((item && item.path) || '');
          if (path) tree.set(path, { lines: Number((item && item.lines) || 0), carried: true });
        }
      } catch (error) {
        tree.clear();
      }
    }
  }
  for (const entry of entries) tree.set(entry.path, { lines: entry.lines, carried: false });

  const commitId = await io.new();
  const prefix = 'commits/' + repoId + '/' + commitId + '/';

  for (const [path, item] of tree) {
    if (!item.carried || !parent) continue;
    const body = await io.blobGet('commits/' + repoId + '/' + parent.id + '/' + path);
    if (body === null) {
      tree.delete(path);
      continue;
    }
    await io.blobPut(prefix + path, body, 'text/plain; charset=utf-8');
  }
  for (const entry of entries) {
    await io.blobPut(prefix + entry.path, entry.content, 'text/plain; charset=utf-8');
  }

  const manifest = JSON.stringify({
    files: Array.from(tree.entries()).map(([path, item]) => ({ path, lines: item.lines })),
  });
  await io.blobPut(prefix + 'manifest.json', manifest, 'application/json');

  const commit = {
    id: commitId,
    repoId,
    branch,
    parentId: parent ? parent.id : '',
    message,
    author: actor.name || actor.id,
    files: tree.size,
    lines: Array.from(tree.values()).reduce((sum, item) => sum + item.lines, 0),
    createdAt: new Date().toISOString(),
  };
  await io.insert('Commit', commit);

  const found = await io.find('Branch', { where: { repoId, name: branch }, limit: 1 });
  const head = (found.items || [])[0];
  if (head) {
    await io.update('Branch', head.id, { headCommitId: commitId, updatedAt: commit.createdAt });
  } else {
    await io.insert('Branch', {
      id: await io.new(),
      repoId,
      name: branch,
      headCommitId: commitId,
      updatedAt: commit.createdAt,
    });
  }
  return { result: commit };
}
