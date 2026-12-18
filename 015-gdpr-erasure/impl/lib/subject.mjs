// Shared by create and the demo seed: the address never leaves the request, and
// both bodies derive the same sha256 subject key from the same salt.
const SUBJECT_SALT = 'arcod-demo-v1|';

export async function subjectHash(io, email) {
  return io.digest('sha256', SUBJECT_SALT + String(email));
}
