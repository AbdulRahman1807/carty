/** Staff who get order emails (backend: Organization::MAX_ORDER_NOTIFICATION_EMAILS). */
export const MAX_NOTIFICATION_EMAILS = 5;

const EMAIL_PATTERN = /^[^\s@,]+@[^\s@,]+\.[^\s@,]+$/;

/** "a@x.com, b@y.com" -> ["a@x.com", "b@y.com"]. Accepts commas, semicolons or new lines. */
export function parseEmailList(value: string): string[] {
  return value
    .split(/[,;\n]/)
    .map((email) => email.trim())
    .filter(Boolean);
}

/** A message for the field, or null when the list is valid. The server validates it too. */
export function notificationEmailsError(value: string): string | null {
  const emails = parseEmailList(value);
  if (emails.length > MAX_NOTIFICATION_EMAILS) return `Use at most ${MAX_NOTIFICATION_EMAILS} addresses.`;
  const invalid = emails.filter((email) => !EMAIL_PATTERN.test(email));
  return invalid.length ? `Not a valid email: ${invalid.join(', ')}` : null;
}
