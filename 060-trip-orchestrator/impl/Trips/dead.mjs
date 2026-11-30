// Dead letters on every topic the edge consumes.
export async function dead(input, io) {
  const bookings = await io.queueDead('bookings');
  const notifications = await io.queueDead('notifications');
  return { result: [...(bookings || []), ...(notifications || [])].map((item) => JSON.stringify(item)) };
}
