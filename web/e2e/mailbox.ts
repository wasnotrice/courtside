// The dev server's mailbox (http://localhost:4000/dev/mailbox), where sign-in codes and
// invites land in dev. Emails go out in the background, so wait for them with MAIL_WAIT.
import { request } from '@playwright/test';

const API = process.env.COURTSIDE_API ?? 'http://localhost:4000';

/** How long to wait for an email to reach the mailbox. */
export const MAIL_WAIT = { timeout: 15_000 };

export type Mail = { to: unknown; subject: string; text_body: string };

/** The emails sent to `email`, newest first. */
export async function mailTo(email: string): Promise<Mail[]> {
	const api = await request.newContext();
	const { data } = (await (await api.get(`${API}/dev/mailbox/json`)).json()) as { data: Mail[] };
	await api.dispose();
	return data.filter((m) => JSON.stringify(m.to).includes(email));
}

/** The six-digit codes in the emails sent to `email`, newest first. */
export async function codesFor(email: string): Promise<string[]> {
	return (await mailTo(email)).map((m) => m.text_body.match(/\b\d{6}\b/)?.[0]).filter((c): c is string => !!c);
}
