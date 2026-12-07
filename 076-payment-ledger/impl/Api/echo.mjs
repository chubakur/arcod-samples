// request() is the live HTTP request: method, path, query, headers. The
// wildcard route leaves the rest of the path in suffix (#99).
export async function echo(input, io) {
  const req = request();
  if (!req) return { error: 'Invalid' };
  return {
    result: {
      method: String(req.method || ''),
      path: String(req.path || ''),
      suffix: String(req.suffix || ''),
      query: JSON.stringify(req.query || {}),
      apiKey: String((req.headers && req.headers['x-api-key']) || ''),
      authenticated: String((req.headers && req.headers['authorization']) || ''),
    },
  };
}
