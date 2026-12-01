export async function listEmployees(input, io) {
  const rows = await io.find('Employee', { where: { active: true }, limit: 200 });
  return { result: rows.items };
}
