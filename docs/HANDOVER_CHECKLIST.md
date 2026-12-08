# Handover checklist

Use this when handing a finished store to a client. Setup and deployment are in [CLIENT_PROVISIONING_GUIDE.md](../CLIENT_PROVISIONING_GUIDE.md).

## Before the handover meeting

- [ ] The store runs at the client's own domain over HTTPS.
- [ ] Backups run and a restore has been tested ([DISASTER_RECOVERY_RUNBOOK.md](../DISASTER_RECOVERY_RUNBOOK.md)).
- [ ] Razorpay is in live mode with the client's own account, and the webhook has been received.
- [ ] Error reporting is on: `SENTRY_DSN` (Ruby project) and `STOREFRONT_SENTRY_DSN` (JavaScript project) are set from sentry.io or a self-hosted GlitchTip, and a test error has arrived. Agree who receives the alerts.
- [ ] Every item on **Settings → Store status → Launch checklist** is complete, except publishing.
- [ ] One test order has been placed, shipped, delivered and refunded, then removed or noted.
- [ ] Demo or placeholder products, banners and text are removed.
- [ ] The product search index is built (`bin/rails search:reindex`), so search forgives typos.
- [ ] About and FAQ are written under **Online store → About and FAQ**, or left empty on purpose (an empty page isn't linked from the footer).

## In the meeting

- [ ] The client signs in to the owner account and changes the password.
- [ ] The client verifies their email address.
- [ ] Walk through [STORE_OWNER_GUIDE.md](STORE_OWNER_GUIDE.md): orders, shipping, cash on delivery, returns, products (specifications, sizes and colours), reviews (including reports and replies), online store.
- [ ] The client invites their staff under **Settings → Team**.
- [ ] Agree whether review request emails stay on (**Settings → Store details**). They email each customer once, a week after delivery, so a store with many recent orders sends a batch when they're first on.
- [ ] The client publishes the store.

## Give the client

- [ ] The store owner guide.
- [ ] Their store address and admin address (`/admin`).
- [ ] Who to contact for help, and the support terms agreed.

## Hand over or record

- [ ] Domain registrar, DNS and hosting accounts are in the client's name, or it is written down who holds them.
- [ ] Razorpay and email-sending accounts are in the client's name.
- [ ] No setup or test admin accounts remain.
