// Registrar requests a loan. The artifact must exist and be available; the
// loan stays pending until the Go Conservator, Python Actuary and finalizeLoan
// finish.
function rlRows(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function requestLoan(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('registrar')) return { error: 'Forbidden' };
  const number = String(input.number || '').trim().toUpperCase();
  const borrowerEmail = String(input.borrowerEmail || '').trim().toLowerCase();
  const borrowerName = String(input.borrowerName || '').trim();
  const artifactCode = String(input.artifactCode || '').trim().toUpperCase();
  const destinationCity = String(input.destinationCity || '').trim();
  const distanceKm = Number(input.distanceKm);
  const days = Number(input.days);
  const crateTempC = Number(input.crateTempC);
  if (!/^LOAN-[0-9]{4}$/.test(number)) return { error: 'Invalid' };
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(borrowerEmail)) return { error: 'Invalid' };
  if (borrowerName.length < 2 || borrowerName.length > 100) return { error: 'Invalid' };
  if (!/^ART-[0-9]{3}$/.test(artifactCode)) return { error: 'Invalid' };
  if (destinationCity.length < 2 || destinationCity.length > 80) return { error: 'Invalid' };
  if (!Number.isInteger(distanceKm) || distanceKm < 1 || distanceKm > 5000) return { error: 'Invalid' };
  if (!Number.isInteger(days) || days < 1 || days > 365) return { error: 'Invalid' };
  if (!Number.isInteger(crateTempC) || crateTempC < -30 || crateTempC > 60) return { error: 'Invalid' };
  const found = rlRows(await io.find('Artifact', { where: { code: artifactCode }, limit: 1 }));
  if (found.length === 0) return { error: 'Invalid' };
  const art = found[0];
  if (art.available === false) return { error: 'Conflict' };
  const duplicate = rlRows(await io.find('Loan', { where: { number }, limit: 1 }));
  if (duplicate.length > 0) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const loanKey = 'loans/' + id + '.json';
  const snapshot = {
    loanId: id,
    number,
    borrowerEmail,
    borrowerName,
    artifactCode,
    destinationCity,
    distanceKm,
    days,
    crateTempC,
    createdAt: now,
  };
  await io.blobPut(loanKey, JSON.stringify(snapshot), 'application/json');
  const row = {
    id,
    number,
    borrowerEmail,
    borrowerName,
    artifactCode,
    destinationCity,
    distanceKm,
    days,
    crateTempC,
    state: 'pending',
    reason: '',
    assessmentKey: '',
    policyKey: '',
    policyCsvKey: '',
    policyNo: '',
    coverageCents: 0,
    premiumCents: 0,
    taxCents: 0,
    totalCents: 0,
    decidedAt: '',
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Loan', row);
  await io.queuePublish('loan_requested', {
    loanId: id,
    loanKey,
    artifactCode,
  });
  return {
    result: {
      loanId: id,
      number,
      artifactCode,
      state: 'pending',
    },
  };
}
