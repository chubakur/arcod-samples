export async function attachManifest(input, io) {
  const roomId = String(input.roomId || '');
  if (!roomId) return { result: { ok: false } };
  const room = await io.fetch('Room', roomId);
  if (!room) return { result: { ok: false } };
  const rows = Number(input.rows || 0);
  const clean = Number(input.clean || 0);
  const flagged = Number(input.flagged || 0);
  const totalBytes = Number(input.totalBytes || 0);
  const reportKey = String(input.reportKey || '');
  const now = new Date().toISOString();
  const existing = await io.fetch('Manifest', roomId);
  if (existing) {
    await io.update('Manifest', roomId, { rows, clean, flagged, totalBytes, reportKey });
  } else {
    await io.insert('Manifest', {
      id: roomId,
      roomId,
      rows,
      clean,
      flagged,
      totalBytes,
      reportKey,
      createdAt: now,
    });
  }
  await io.update('Room', roomId, { phase: 'indexed', updatedAt: now });
  if (room.ownerEmail) {
    await io.mailSend({
      from: 'vault@data-room.test',
      to: String(room.ownerEmail),
      subject: 'Data room manifest is ready — ' + room.name,
      text: 'Rows: ' + rows + ', clean: ' + clean + ', flagged: ' + flagged + String.fromCharCode(10)
        + 'Object: ' + reportKey + String.fromCharCode(10),
    });
  }
  return { result: { ok: true, roomId, rows } };
}
