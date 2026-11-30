// The customer sees only their own trips.
export async function myTrips(input, io) {
  const actor = await io.actor();
  const page = await io.find('Trip', {
    where: { customerId: actor.id },
    order: 'createdAt desc',
    limit: 100,
  });
  return { result: page.items };
}
