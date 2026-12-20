# SalientConnect backend (Supabase): setup guide

This package holds the database design for SalientConnect: tables, a double-entry money ledger, all business rules, and the security rules that decide who can see what. It has been tested against a local PostgreSQL engine with 87 automated checks (see Testing). It is **not yet connected** to the two apps or to Paystack.

## 1. Set up

1. Create a Supabase project. Choose the data region deliberately: ask your lawyer about transfers of NIN, photo and bill data outside Nigeria before you pick. Use a strong database password and keep it in a password manager.
2. Open **SQL Editor** and run, in order: `01_schema.sql`, then `02_functions.sql`.
3. Create your four staff users under **Authentication > Users**, turn on multi-factor authentication for each, then run `03_staff_template.sql` with their user ids pasted in.
4. Check **Storage**: a private bucket named `kyc` should exist (2 MB limit, JPEG and PNG only).
5. Schedule the 60-day reserve release (needs the `pg_cron` extension, enabled under Database > Extensions):
   `select cron.schedule('release-reserves', '0 * * * *', 'select public.fn_release_reserves()');`
6. Turn on daily backups, and point-in-time recovery if your plan allows it. This is financial data.
7. Create a separate Supabase project for testing and keep production for the pilot only.

## 2. How money works

- Every amount is in **kobo** (₦1 = 100 kobo), stored as whole numbers.
- Money is never edited. Every movement is a row pair in the append-only ledger (an update or delete raises an error). A balance is the sum of an account's entries.
- Account kinds: `wallet` (customer), `escrow` and `fee_hold` (per job), `payable` (artisan, withdrawable), `reserve` (artisan, locked), `withdrawal_hold`, `revenue` (company), and `external` (the outside world).
- Rates live in the `settings` table (commission, service fee, inspection formula, 75% rates, 60 days). Only the Owner can change them, and each change is logged.
- Customer top-ups are idempotent by Paystack reference, so a repeated webhook cannot credit twice.
- Artisan earnings pay out 75% to `payable` at once and 25% to `reserve`. The reserve releases after 60 days. A withdrawal can only draw on `payable`, which enforces the limit in the database itself.

## 3. Who can do what

- **Customers and businesses:** see their own jobs, wallet, escrow and chat. They act only through `rpc_` functions (post job, pay fee, approve quote, release payment, cancel, dispute, review).
- **Artisans:** see open jobs in their registered trades, and their own jobs and balances. They cannot accept jobs or withdraw until verified.
- **Support (first reviewer):** reads disputes, flagged jobs and identity checks with **no money figures**, and recommends decisions. No access to the ledger or revenue.
- **Reviewer (final approver):** sees case amounts, confirms or overrides recommendations. Cannot pay out.
- **Finance:** sees the ledger, revenue and withdrawals; releases dispute payouts and approves withdrawals. No access to identity data.
- **Owner:** everything, including settings and the full audit log.

Staff read data through role-checked views (`v_staff_disputes`, `v_staff_kyc`, `v_staff_flags`, `v_staff_withdrawals`), not raw tables. Customers see artisans through `public_artisans`.

## 4. What still has to be built

1. **Edge Functions** (server code that holds the secret keys):
   - start a Paystack payment for a wallet top-up;
   - Paystack webhook: verify the signature, then call `fn_credit_wallet`, `fn_withdrawal_paid` or `fn_withdrawal_failed`;
   - resolve and save a bank account (`fn_add_bank_account`);
   - send an approved withdrawal as a Paystack transfer;
   - identity provider check for NIN and face match.
2. **Wiring the two apps** to Supabase, using only the public (anon) key in the pages.
3. **Phone OTP sign-in** (needs an SMS provider).

## 5. Security checklist

- The `service_role` key and Paystack secret key live only in Edge Function secrets. Never put them in a page, a Netlify file or a chat. If one leaks, rotate it at once.
- Keep row-level security on for every table. Re-run the tests after any change to the SQL.
- Require multi-factor authentication for staff, and review the audit log regularly.
- Have someone independent review the security rules before real NINs, photos and bills go in.

## 6. Assumptions to confirm with your lawyer and Paystack

- After a dispute, the inspection fee stays with the artisan, less the platform's 10% share. Commission applies to the amount awarded to the artisan.
- The 25% reserve is held per job and released 60 days after completion or resolution.
- Refunds go back to the customer's wallet, not to the original card. Paystack's transaction fees are not yet modelled.
- Holding customer funds and the reserve in the ledger does not by itself settle where the real money is held. That is the custody question in the legal brief.

## 7. Testing

`tests/` contains the automated checks. They run the full job lifecycle, the money maths, the two-stage reviews, the withdrawal and reserve rules, chat blocking and the role permissions against a local PostgreSQL engine:

    cd tests && npm install && npm test

Expected result: `passed 87, failed 0`. (The harness stubs Supabase's `auth` and `storage` schemas so the SQL can run outside Supabase.)
