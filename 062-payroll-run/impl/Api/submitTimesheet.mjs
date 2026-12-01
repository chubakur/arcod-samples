// The employee is resolved from the Keycloak username, never from the body.
// One timesheet per employee and month; a second submission is a conflict.
const SHEET_MONTH = /^[0-9]{4}-(0[1-9]|1[0-2])$/;

export async function submitTimesheet(input, io) {
  const actor = await io.actor();
  const month = String(input.month || '').trim();
  const days = Number(input.daysWorked);
  const overtime = Number(input.overtimeHours);

  if (!SHEET_MONTH.test(month)) return { error: 'Invalid' };
  if (!Number.isInteger(days) || days < 0 || days > 31) return { error: 'Invalid' };
  if (!Number.isInteger(overtime) || overtime < 0 || overtime > 200) return { error: 'Invalid' };

  const found = await io.find('Employee', { where: { username: actor.name }, limit: 1 });
  const employee = found.items[0];
  if (!employee) return { error: 'NotFound' };

  const existing = await io.find('Timesheet', {
    where: { employeeId: employee.id, month },
    limit: 1,
  });
  if (existing.items.length > 0) return { error: 'Conflict' };

  const row = {
    id: await io.new(),
    employeeId: employee.id,
    month,
    daysWorked: days,
    overtimeHours: overtime,
    submittedAt: new Date().toISOString(),
  };
  await io.insert('Timesheet', row);
  return { result: row };
}
